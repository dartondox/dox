#!/usr/bin/env bash
# Prints tested=true when the workflow file $1 (test.yaml, fuzz.yml, ...)
# already passed on a commit of this repo with the same tree (the same
# files) as $GITHUB_SHA. Else it prints tested=false.
#
# Why: a PR must be up to date with main before it merges (the main
# ruleset). So its squash commit on main has the same tree as the PR head,
# which CI tested already. A second run on main tests the same files
# again. A merge with --admin of a PR that is not up to date gives a new
# tree, so main runs everything again.
#
# Only runs of this repo count. A fork PR runs its own workflow files,
# so its result is not trusted. Any API error or no match gives false.
#
# ponytail: same files, same result. Ceiling: a PR branch can use sibling
# clones of the branch with the same name (ci/clone-siblings.sh), and main
# uses the sibling mains. The main of a sibling then is not tested here
# again. The next code push to main, the tag tests and dox-test do.
#
# Env: GITHUB_SHA, GITHUB_REPOSITORY, GITHUB_RUN_ID, and GH_TOKEN with
# actions: read. Needs the git history of $GITHUB_SHA (any depth).
set -uo pipefail
cd "$(dirname "$0")/.."

workflow="$1"
tested=false
tree=$(git rev-parse "$GITHUB_SHA^{tree}" 2>/dev/null) || tree=""
if [ -n "$tree" ]; then
  ids=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/$workflow/runs?status=success&per_page=100" \
    --jq ".workflow_runs[]
      | select(.conclusion == \"success\"
        and .head_commit.tree_id == \"$tree\"
        and .head_repository.full_name == \"$GITHUB_REPOSITORY\"
        and .id != $GITHUB_RUN_ID)
      | \"\(.id) \(.event) \(.head_branch)\"") || ids=""
  if [ -n "$ids" ]; then
    tested=true
    echo "same tree $tree passed in:" >&2
    echo "$ids" >&2
  fi
fi
echo "tested=$tested"
