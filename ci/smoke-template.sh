#!/usr/bin/env bash
# Smoke test of a new app made from the released template, on the Dox
# packages of this commit. It catches a change that breaks apps, the
# template, dox_queue or dox_scheduler before it is merged.
#
# Steps: `dox create` (the CLI from ../dox-cli, on the same local packages),
# override all Dox packages
# with this repo (and with ../dox-orm, ../dox-auth, ../dox-openapi,
# ../dox-validation, ../dox-socketio, ../dox-storage, ../dox-queue,
# ../dox-mailer, ../dox-view, ../dox-scheduler when they are there, see
# ci/clone-siblings.sh),
# build_runner, analyze, the template tests, migrate, `dox build`, then
# start the AOT server and call its routes.
#
# Env: TEMPLATE_VERSION (optional) is passed to `dox create --version`.
# Without it, `dox create` picks the newest template of this major.
# A dox-sample branch with the same name as the PR wins over both (not on
# a tag).
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)

# Prints a pubspec_overrides.yaml that points every Dox package to this
# repo and the clones next to it.
overrides() {
  echo "# the Dox packages of this commit, not the ones on pub.dev"
  echo "dependency_overrides:"
  for dir in "$root"/packages/*/ "$root"/../dox-orm/packages/*/ \
    "$root"/../dox-auth/packages/*/ "$root"/../dox-openapi/ "$root"/../dox-validation/ \
    "$root"/../dox-socketio/ "$root"/../dox-storage/ \
    "$root"/../dox-queue/packages/*/ "$root"/../dox-mailer/ "$root"/../dox-view/ \
    "$root"/../dox-scheduler/ "$root"/../ioredis/ \
    "$root"/../dox-http-native/ "$root"/../dox-http-native/packages/*/ \
    "$root"/../dox-postgres-native/ "$root"/../dox-mysql-native/; do
    [ -f "$dir/pubspec.yaml" ] || continue
    # the root of a pub workspace is not a package
    if grep -q '^workspace:' "$dir/pubspec.yaml"; then continue; fi
    name=$(sed -nE 's/^name:[[:space:]]*([a-z0-9_]+).*/\1/p' "$dir/pubspec.yaml")
    printf '  %s:\n    path: %s\n' "$name" "${dir%/}"
  done
}

# The CLI lives in its own repo. ci/clone-siblings.sh clones it.
# It uses the local packages too: in a release, the new versions are not
# on pub.dev yet. A local pubspec_overrides.yaml of your own is kept.
cli="$root/../dox-cli"
[ -f "$cli/pubspec.yaml" ] || { echo "::error::no ../dox-cli, run ci/clone-siblings.sh"; exit 1; }
if [ -n "${CI:-}" ] || [ ! -f "$cli/pubspec_overrides.yaml" ]; then
  overrides > "$cli/pubspec_overrides.yaml"
fi
[ -z "${CI:-}" ] || "$root/ci/system-sqlite.sh" "$cli/pubspec.yaml"
dart pub global activate --source path "$cli" >/dev/null
export PATH="$PATH:$HOME/.pub-cache/bin"

work=$(mktemp -d)
cd "$work"
dox create smoke_app ${TEMPLATE_VERSION:+--version "$TEMPLATE_VERSION"}
# `dox create` prints its errors, so check the result here
[ -f smoke_app/pubspec.yaml ] || { echo "::error::dox create made no app"; exit 1; }

# A PR that also changes the template: when dartondox/dox-sample has a
# branch with the same name as this PR (like ci/clone-siblings.sh), the
# app is made from that branch, not the released template. On a tag it
# stays the released template.
branch=${GITHUB_HEAD_REF:-${GITHUB_REF_NAME:-}}
sample=https://github.com/dartondox/dox-sample.git
if [ "${GITHUB_REF_TYPE:-}" != tag ] && [ -n "$branch" ] &&
  git ls-remote --exit-code "$sample" "refs/heads/$branch" >/dev/null; then
  echo "template: dox-sample branch $branch"
  rm -rf smoke_app
  git clone -q --depth 1 --branch "$branch" "$sample" smoke_app
  rm -rf smoke_app/.git
  # what `dox create` does: the project name, and .env with a new key
  grep -rlI dox_sample smoke_app | while read -r f; do
    sed -i.bak 's/dox_sample/smoke_app/g' "$f" && rm "$f.bak"
  done
  cp smoke_app/.env.example smoke_app/.env
  (cd smoke_app && dox key:generate --force)
fi
cd smoke_app
# a port that a dev server on 3000 does not hold
port=39123
sed -i.bak "s/^APP_PORT=.*/APP_PORT=$port/" .env && rm .env.bak

overrides > pubspec_overrides.yaml

# On CI, the sqlite3 hook uses the runner's SQLite, no download from
# GitHub. Not locally: the script may run sudo apt-get.
[ -z "${CI:-}" ] || "$root/ci/system-sqlite.sh" pubspec.yaml

dart pub get
dart run build_runner build --delete-conflicting-outputs
dart analyze --fatal-infos
dart test --concurrency=1
dox migrate
dox build

# the AOT server, run like in production
cp .env build/bundle/.env
cd build/bundle
./bin/server > "$work/server.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null || true' EXIT

ok=""
for _ in $(seq 1 30); do
  if curl -fsS "http://127.0.0.1:$port/ping" >/dev/null 2>&1; then ok=1; break; fi
  sleep 1
done
if [ -z "$ok" ]; then
  echo "::error::the server did not answer /ping"
  cat "$work/server.log"
  exit 1
fi

for path in /ping /api/ping; do
  echo "GET $path -> $(curl -fsS "http://127.0.0.1:$port$path")"
done
# an unknown route must be a 404, not a crash
code=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/no-such-route")
[ "$code" = 404 ] || { echo "::error::/no-such-route gave $code, want 404"; exit 1; }
echo "smoke test passed"
