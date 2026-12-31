#!/usr/bin/env bash
#
# cleanup-branch.sh — Sync `main`, prune stale refs, and delete a merged branch across multiple repos.
#
# Scans immediate subdirectories for Git repositories (up to maxdepth 2),
# runs them in parallel, and for each repo where the target branch is merged:
#   1. Switches to `main`, pulls the latest changes, and prunes stale remote-tracking refs.
#   2. Deletes the local branch if it exists (force-delete via `-D`).
#   3. Deletes the remote branch on `origin` if it exists.
#
# Merge detection:
#   1. Checks GitHub PR state via `gh pr view` (handles squash & rebase merges).
#   2. Falls back to `git merge-base --is-ancestor` against `origin/main` if no
#      merged PR is found (for direct git merges).
#
# Repos where the branch is unmerged (or missing) are left untouched.
# Per-repo output is buffered so parallel logs do not interleave.
#
# Configuration:
#   MAX_JOBS  Maximum number of repositories to process in parallel.
#
# Usage:
#   chmod +x cleanup-branch.sh
#   ./cleanup-branch.sh <branch>
#
# Requirements:
#   - bash, git, find, xargs, GitHub CLI (`gh` authenticated)
#   - Non-interactive git auth (SSH key or credential helper) for parallel pulls/pushes.
#
set -euo pipefail

MAX_JOBS=5
BRANCH="${1:-}"

if [[ -z "$BRANCH" ]]; then
  echo "Usage: $0 <branch>" >&2
  exit 1
fi

is_branch_merged() {
  local repo="$1"
  local branch="$2"
  local pr_state

  # 1. Check GitHub PR state (works for squash, rebase, and regular merges)
  pr_state="$(cd "$repo" && gh pr view "$branch" --json state --jq '.state' 2>/dev/null || true)"
  if [[ "$pr_state" == "MERGED" ]]; then
    return 0
  fi

  # 2. Fallback: check local git history against origin/main
  if git -C "$repo" show-ref --verify --quiet "refs/heads/$branch" &&
     git -C "$repo" show-ref --verify --quiet "refs/remotes/origin/main" &&
     git -C "$repo" merge-base --is-ancestor "refs/heads/$branch" "refs/remotes/origin/main" 2>/dev/null; then
    return 0
  fi

  return 1
}

cleanup_repo() {
  local repo branch has_local has_remote out=""
  repo=$(dirname "$1")
  branch="$2"

  # Skip if not a valid git worktree (e.g., bare/corrupt/submodule edge cases)
  if ! git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    return 0
  fi

  has_local="false"
  has_remote="false"

  git -C "$repo" show-ref --verify --quiet "refs/heads/$branch" && has_local="true"
  git -C "$repo" ls-remote --exit-code --heads origin "$branch" >/dev/null 2>&1 && has_remote="true"

  # Nothing to clean up if the branch doesn't exist locally or remotely
  if [[ "$has_local" == "false" && "$has_remote" == "false" ]]; then
    return 0
  fi

  out+="=== [$repo] ==="$'\n'

  if ! is_branch_merged "$repo" "$branch"; then
    out+="[$repo] [SKIP] Branch $branch is not merged — skipping"$'\n'
    printf "%s" "$out"
    return 0
  fi

  if ! out+="$(git -C "$repo" switch main 2>&1)"$'\n' ||
     ! out+="$(git -C "$repo" pull origin main 2>&1)"$'\n'; then
    out+="[$repo] [ERROR] Failed to switch/pull main — skipping branch deletion"$'\n'
    printf "%s" "$out"
    return 0
  fi

  if [[ "$has_local" == "true" ]]; then
    out+="[$repo] Deleting local branch $branch..."$'\n'
    out+="$(git -C "$repo" branch -D "$branch" 2>&1)"$'\n'
  fi

  if [[ "$has_remote" == "true" ]]; then
    out+="[$repo] Deleting remote branch $branch..."$'\n'
    out+="$(git -C "$repo" push origin --delete "$branch" 2>&1)"$'\n'
  fi

  out+="[$repo] Pruning stale remote-tracking refs..."$'\n'
  out+="$(git -C "$repo" fetch --prune origin 2>&1)"$'\n'

  printf "%s" "$out"
}

export -f is_branch_merged cleanup_repo

find . -maxdepth 2 -type d -name ".git" -print0 |
  xargs -0 -n 1 -P "$MAX_JOBS" bash -c 'cleanup_repo "$2" "$1"' _ "$BRANCH"