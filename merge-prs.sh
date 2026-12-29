#!/usr/bin/env bash
#
# merge-prs.sh — Merge open GitHub PRs for a target branch across multiple repos.
#
# Scans immediate subdirectories for Git repositories, runs them in parallel,
# and for each repo with an OPEN PR for the target branch:
#   - Default:       queues auto-merge (`--auto`) until checks & reviews pass.
#   - --skip-review: verifies all CI checks have passed (skips pending/failing),
#                    then merges with `--admin` to bypass the review requirement.
#   - -f / --force:  merges immediately with `--admin`, bypassing both CI & reviews.
#
# Per-repo output is buffered so parallel logs do not interleave.
#
# Configuration:
#   MERGE_METHOD   Merge strategy: --squash, --merge, or --rebase (default: --squash).
#   MAX_JOBS       Maximum number of repositories to process in parallel.
#   DELETE_BRANCH  Set to "true" to pass --delete-branch to `gh pr merge`.
#
# Usage:
#   chmod +x merge-prs.sh
#   ./merge-prs.sh <branch>                # Normal merge (with --auto)
#   ./merge-prs.sh --skip-review <branch>  # Require passing CI, bypass review as admin
#   ./merge-prs.sh --force <branch>        # Bypass both CI and review as admin
#
# Requirements:
#   - bash, git, xargs, jq, GitHub CLI (`gh` authenticated)
#   - Admin permissions on the repos for --skip-review or --force.
#
set -euo pipefail

MERGE_METHOD="--squash"
MAX_JOBS=5
DELETE_BRANCH="true"

MODE="auto" # auto | skip-review | force
BRANCH=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-review)
      MODE="skip-review"
      shift
      ;;
    -f|--force)
      MODE="force"
      shift
      ;;
    -h|--help)
      sed -n '3,26p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      BRANCH="$1"
      shift
      ;;
  esac
done

if [[ -z "$BRANCH" ]]; then
  echo "Usage: $0 [--skip-review | -f|--force] <branch>" >&2
  exit 1
fi

check_ci_status() {
  local repo="$1"
  local branch="$2"

  (cd "$repo" && gh pr view "$branch" --json statusCheckRollup --jq '
    (.statusCheckRollup // []) as $checks |
    if ($checks | length) == 0 then
      "PASS"
    elif any($checks[];
      (.__typename == "CheckRun" and (.status != "COMPLETED")) or
      (.__typename == "StatusContext" and (.state == "PENDING" or .state == "EXPECTED"))
    ) then
      "PENDING"
    elif any($checks[];
      (.__typename == "CheckRun" and (.conclusion != "SUCCESS" and .conclusion != "SKIPPED" and .conclusion != "NEUTRAL")) or
      (.__typename == "StatusContext" and (.state != "SUCCESS"))
    ) then
      "FAIL"
    else
      "PASS"
    end
  ' 2>/dev/null || echo "UNKNOWN")
}

merge_repo() {
  local repo="${1%/}"
  local branch="$2"
  local mode="$3"
  local method="$4"
  local delete_branch="$5"
  local out=""
  local state=""
  local ci_status=""
  local merge_args=("$branch" "$method")

  [[ -d "$repo/.git" ]] || return 0

  state="$(cd "$repo" && gh pr view "$branch" --json state --jq '.state' 2>/dev/null || true)"
  [[ "$state" == "OPEN" ]] || return 0

  out+="==> $repo"$'\n'

  if [[ "$mode" == "skip-review" ]]; then
    ci_status="$(check_ci_status "$repo" "$branch")"
    if [[ "$ci_status" != "PASS" ]]; then
      out+="    [SKIP] CI status is $ci_status — not merging"$'\n'
      printf "%s" "$out"
      return 0
    fi
    merge_args+=(--admin)
  elif [[ "$mode" == "force" ]]; then
    merge_args+=(--admin)
  else
    merge_args+=(--auto)
  fi

  if [[ "$delete_branch" == "true" ]]; then
    merge_args+=(--delete-branch)
  fi

  if merge_out="$(cd "$repo" && gh pr merge "${merge_args[@]}" 2>&1)"; then
    [[ -n "$merge_out" ]] && out+="$merge_out"$'\n'
    case "$mode" in
      skip-review) out+="    [OK] CI passed — merged as admin (review bypassed)"$'\n' ;;
      force)       out+="    [OK] Force-merged PR as admin"$'\n' ;;
      *)           out+="    [OK] Merged (or auto-merge enabled)"$'\n' ;;
    esac
  else
    out+="$merge_out"$'\n'
    out+="    [ERROR] Failed to merge PR in $repo"$'\n'
  fi

  printf "%s" "$out"
}

export -f check_ci_status merge_repo

printf '%s\0' */ |
  xargs -0 -n 1 -P "$MAX_JOBS" bash -c 'merge_repo "$5" "$1" "$2" "$3" "$4"' _ \
    "$BRANCH" "$MODE" "$MERGE_METHOD" "$DELETE_BRANCH"