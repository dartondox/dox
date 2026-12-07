#!/usr/bin/env bash
# Prints tested=true when the workflow file $1 (test.yaml, fuzz.yml, ...)
# already passed on a commit of this repo with the same tree (the same
# files) as $GITHUB_SHA, and that run really tested the change of
# $GITHUB_SHA. Else it prints tested=false.
#
# Why: a PR must be up to date with main before it merges (the main
# ruleset). So its squash commit on main has the same tree as the PR head,
# which CI tested already. A second run on main tests the same files
# again. A merge with --admin of a PR that is not up to date gives a new
# tree, so main runs everything again.
#
# Which run counts, for the commit X = $GITHUB_SHA with parent P:
# - a push run on main of X itself, or
# - a run of a commit H that contains P and does not contain X (the PR
#   head). CI on a branch tests what changed since its merge base with
#   main, which is P or older, so that run tested P..X.
# A branch that starts at X (or after it) has no change of its own: its
# jobs are skipped and its run is green, so it does not count.
#
# A branch run also needs: no sibling repo has a branch of the same name
# (ci/clone-siblings.sh --has-branch). Else that run tested the sibling
# branch, not the sibling main. A merged sibling branch is on its main,
# and its branch is deleted.
#
# Only runs of this repo count. A fork PR runs its own workflow files,
# so its result is not trusted. Any API error or no match gives false.
#
# ponytail: same files, same result. Ceiling: a sibling branch that was
# deleted with no merge is not seen. dox-test still tests the sibling
# mains together.
#
# Env: GITHUB_SHA, GITHUB_REPOSITORY, GITHUB_RUN_ID, and GH_TOKEN with
# actions: read and contents: read. Needs no checkout of the history.
set -uo pipefail

workflow="$1"
repo="$GITHUB_REPOSITORY"
tested=false

# "<tree> <parent>" of X. No parent (first commit): nothing counts.
read -r tree parent < <(gh api "repos/$repo/commits/$GITHUB_SHA" \
  --jq '"\(.commit.tree.sha) \(.parents[0].sha // "")"' 2>/dev/null) || true

# status of `compare/A...B`: ahead or identical when B contains A.
contains() {
  case $(gh api "repos/$repo/compare/$2...$1" --jq .status 2>/dev/null) in
    ahead | identical) return 0 ;;
    *) return 1 ;;
  esac
}

# gh prints the error JSON on a failure: only plain SHAs go on.
sha_re='^[0-9a-f]{40}$'
if [[ ${tree:-} =~ $sha_re && ${parent:-} =~ $sha_re ]]; then
  runs=$(gh api "repos/$repo/actions/workflows/$workflow/runs?status=success&per_page=100" \
    --jq ".workflow_runs[]
      | select(.conclusion == \"success\"
        and .head_commit.tree_id == \"$tree\"
        and .head_repository.full_name == \"$repo\"
        and .id != $GITHUB_RUN_ID)
      | \"\(.id) \(.head_sha) \(.event) \(.head_branch)\"" 2>/dev/null) || runs=""
  while read -r id sha event branch; do
    [ -n "$id" ] || continue
    if [ "$sha" = "$GITHUB_SHA" ]; then
      [ "$event" = push ] && [ "$branch" = main ] || continue
    elif ! contains "$sha" "$parent" || contains "$sha" "$GITHUB_SHA" \
      || "$(dirname "$0")/clone-siblings.sh" --has-branch "$branch" </dev/null; then
      continue
    fi
    tested=true
    echo "tree $tree passed in run $id ($event $branch $sha)" >&2
    break
  done <<< "$runs"
fi
echo "tested=$tested"
