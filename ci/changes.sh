#!/usr/bin/env bash
# Finds the files a push changes, then lets ci/affected.py pick the jobs to
# run. Writes code, tests and examples to $GITHUB_OUTPUT (see
# ci/affected.py). A branch is compared with main, so one docs-only push
# on top of code commits still runs the tests of that code. Tags, and
# pushes with no usable base (new branch, force push), run everything.
# A push to main whose tree already passed on its PR branch runs nothing
# (ci/tested-tree.sh).
#
# Env: BEFORE (github.event.before), GITHUB_REF_TYPE, GITHUB_REF and
# GITHUB_OUTPUT (set by GitHub Actions), and for main GH_TOKEN (see
# ci/tested-tree.sh). Needs the full git history.
set -euo pipefail
cd "$(dirname "$0")/.."

all=0
files=""
if [ "$GITHUB_REF_TYPE" = "tag" ]; then
  all=1
else
  if [ "$GITHUB_REF" = "refs/heads/main" ]; then
    base="$BEFORE"
  else
    base=$(git merge-base origin/main HEAD || true)
  fi
  if [ "$GITHUB_REF" = "refs/heads/main" ] \
    && [ "$(ci/tested-tree.sh test.yaml)" = "tested=true" ]; then
    files=""
  elif git cat-file -e "$base^{commit}" 2>/dev/null; then
    files=$(git diff --name-only "$base" HEAD)
  else
    all=1
  fi
fi

echo "$files"
out=$(ALL=$all python3 ci/affected.py <<< "$files")
echo "$out"
echo "$out" >> "$GITHUB_OUTPUT"
