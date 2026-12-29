#!/usr/bin/env bash
#
# prune-repos.sh — Prune stale remote-tracking branches across multiple repos.
#
# Scans immediate subdirectories for Git repositories (up to maxdepth 2),
# runs them in parallel, and executes `git fetch --prune origin` in each repo.
#
# Per-repo output is buffered so parallel logs do not interleave.
#
# Configuration:
#   MAX_JOBS  Maximum number of repositories to process in parallel.
#
# Usage:
#   chmod +x prune-repos.sh
#   ./prune-repos.sh
#
# Requirements:
#   - bash, git, find, xargs
#   - Non-interactive git auth (SSH key or credential helper) for parallel fetches.
#
set -euo pipefail

MAX_JOBS=8

prune_repo() {
  local repo out=""
  repo=$(dirname "$1")

  out+="=== [$repo] ==="$'\n'
  if out+="$(git -C "$repo" fetch --prune origin 2>&1)"$'\n'; then
    out+="[$repo] [OK] Pruned"$'\n'
  else
    out+="[$repo] [ERROR] Failed to fetch/prune"$'\n'
  fi

  printf "%s" "$out"
}

export -f prune_repo

find . -maxdepth 2 -type d -name ".git" -print0 |
  xargs -0 -n 1 -P "$MAX_JOBS" bash -c 'prune_repo "$1"' _