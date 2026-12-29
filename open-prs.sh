#!/usr/bin/env bash
#
# open-prs.sh — Push a target branch and open GitHub PRs across multiple repos.
#
# Scans immediate subdirectories for Git repositories containing the local
# target branch, runs them in parallel, and for each matching repo:
#   1. Pushes the branch to `origin` and sets upstream tracking (`-u`).
#   2. Checks if a PR already exists for the branch and skips creation if so.
#   3. Opens a new PR using `gh pr create --fill` (commit info as title/body).
#
# Per-repo output is buffered so parallel logs do not interleave.
#
# Configuration:
#   BRANCH    Local branch name to push and open a PR for.
#   MAX_JOBS  Maximum number of repositories to process in parallel.
#             Keep modest (4–8) to avoid hitting GitHub API rate limits.
#
# Usage:
#   chmod +x open-prs.sh
#   ./open-prs.sh
#
# Requirements:
#   - bash, git, xargs, GitHub CLI (`gh` authenticated)
#   - Non-interactive git auth (SSH key or credential helper) for parallel pushes.
#
set -euo pipefail

BRANCH="fix/sequential-primary-keys"
MAX_JOBS=8

process_repo() {
  local repo="${1%/}"
  local branch="$2"
  local out=""

  [[ -d "$repo/.git" ]] || return 0
  git -C "$repo" show-ref --verify --quiet "refs/heads/$branch" || return 0

  out+="==> $repo"$'\n'

  if ! out+="$(git -C "$repo" push -u origin "$branch" 2>&1)"$'\n'; then
    out+="    [ERROR] Failed to push $branch in $repo"$'\n'
    printf "%s" "$out"
    return 0
  fi

  if (cd "$repo" && gh pr view "$branch" >/dev/null 2>&1); then
    out+="    [SKIP] PR already exists for $branch"$'\n'
    printf "%s" "$out"
    return 0
  fi

  if pr_out="$(cd "$repo" && gh pr create --head "$branch" --fill 2>&1)"; then
    out+="$pr_out"$'\n'
    out+="    [OK] PR created"$'\n'
  else
    out+="$pr_out"$'\n'
    out+="    [ERROR] Failed to create PR in $repo"$'\n'
  fi

  printf "%s" "$out"
}

export -f process_repo

printf '%s\0' */ | xargs -0 -n 1 -P "$MAX_JOBS" bash -c 'process_repo "$1" "$2"' _ {} "$BRANCH"