#!/usr/bin/env bash
# Clones the Dox repos that live outside this one next to it:
# ../dox-orm, ../dox-auth, ../dox-openapi, ../dox-validation,
# ../dox-socketio, ../dox-storage, ../dox-queue, ../dox-scheduler,
# ../dox-mailer, ../dox-cli, ../dox-inertia, ../dox-view, ../ioredis, ../dox-http-native,
# ../dox-postgres-native and ../dox-mysql-native. The examples
# (their pubspec_overrides.yaml), ci/use-siblings.sh,
# ci/smoke-template.sh and the dox-test CI use these clones, so they run
# on the newest code of those packages.
# A repo with a branch of the same name as this one (eg. a PR that
# changes both repos) is cloned on that branch, else on main.
# A folder that is already there is kept (local dev).
#
# `ci/clone-siblings.sh --has-branch <name>` clones nothing. It exits 0
# when one of these repos has a branch <name>, else 1 (ci/tested-tree.sh).
set -euo pipefail
parent=$(cd "$(dirname "$0")/../.." && pwd)
branch=${GITHUB_HEAD_REF:-${GITHUB_REF_NAME:-}}
repos="dox-orm dox-auth dox-openapi dox-validation dox-socketio dox-storage dox-queue dox-mailer dox-scheduler dox-cli dox-inertia dox-view ioredis
  dox-http-native dox-postgres-native dox-mysql-native"

if [ "${1:-}" = --has-branch ]; then
  for repo in $repos; do
    # exit code 2: no such branch. Any other error counts as a branch.
    rc=0
    git ls-remote --exit-code "https://github.com/dartondox/$repo.git" "refs/heads/$2" >/dev/null || rc=$?
    [ "$rc" -eq 2 ] || exit 0
  done
  exit 1
fi

for repo in $repos; do
  if [ -d "$parent/$repo" ]; then
    echo "$parent/$repo is there"
    continue
  fi
  url="https://github.com/dartondox/$repo.git"
  # refs/heads/ makes it an exact match. A bare name also matches
  # branches that end with it (feat/main matches main).
  if [ -n "$branch" ] && git ls-remote --exit-code "$url" "refs/heads/$branch" >/dev/null; then
    echo "$repo: branch $branch"
    git clone --depth 1 --branch "$branch" "$url" "$parent/$repo"
  else
    git clone --depth 1 "$url" "$parent/$repo"
  fi
done
