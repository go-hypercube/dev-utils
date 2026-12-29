#!/usr/bin/env bash
#
# open-prs.sh — Push a target branch and open GitHub PRs across multiple repos.
#
# Scans immediate subdirectories for Git repositories containing the local
# target branch, runs them in parallel, and for each matching repo:
#   1. Pushes the branch to `origin` and sets upstream tracking (`-u`).
#   2. Checks if a PR already exists for the branch and skips creation if so.
#   3. Opens a new PR using `gh pr create --fill --assignee "$ASSIGNEE"`.
#
# Per-repo output is buffered so parallel logs do not interleave.
#
# Configuration:
#   MAX_JOBS  Maximum number of repositories to process in parallel.
#             Keep modest (4–8) to avoid hitting GitHub API rate limits.
#   ASSIGNEE  GitHub username to assign each created PR to (or "@me").
#
# Usage:
#   chmod +x open-prs.sh
#   ./open-prs.sh <branch>
#
# Requirements:
#   - bash, git, xargs, GitHub CLI (`gh` authenticated)
#   - Non-interactive git auth (SSH key or credential helper) for parallel pushes.
#
set -euo pipefail

MAX_JOBS=5
ASSIGNEE="Nidal-Bakir"
BRANCH="${1:-}"

if [[ -z "$BRANCH" ]]; then
  echo "Usage: $0 <branch>" >&2
  exit 1
fi

process_repo() {
  local repo="${1%/}"
  local branch="$2"
  local assignee="$3"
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

  if pr_out="$(cd "$repo" && gh pr create --head "$branch" --fill --assignee "$assignee" 2>&1)"; then
    out+="$pr_out"$'\n'
    out+="    [OK] PR created and assigned to $assignee"$'\n'
  else
    out+="$pr_out"$'\n'
    out+="    [ERROR] Failed to create PR in $repo"$'\n'
  fi

  printf "%s" "$out"
}

export -f process_repo

printf '%s\0' */ |
  xargs -0 -n 1 -P "$MAX_JOBS" bash -c 'process_repo "$3" "$1" "$2"' _ "$BRANCH" "$ASSIGNEE"
