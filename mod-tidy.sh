#!/usr/bin/env bash
#
# go-tidy.sh — Run `go mod tidy` across multiple Go repositories in parallel.
#
# Scans immediate subdirectories (up to maxdepth 2) for `go.mod` files,
# runs them in parallel, and executes `go mod tidy` in each module directory.
#
# Per-repo output is buffered so parallel logs do not interleave.
#
# Configuration:
#   MAX_JOBS  Maximum number of repositories to process in parallel.
#
# Usage:
#   chmod +x go-tidy.sh
#   ./go-tidy.sh
#
# Requirements:
#   - bash, go, find, xargs
#
set -euo pipefail

MAX_JOBS=8

tidy_repo() {
  local repo out=""
  repo=$(dirname "$1")

  out+="=== [$repo] ==="$'\n'
  if out+="$(cd "$repo" && go mod tidy 2>&1)"$'\n'; then
    out+="[$repo] [OK] go mod tidy completed"$'\n'
  else
    out+="[$repo] [ERROR] go mod tidy failed"$'\n'
  fi

  printf "%s" "$out"
}

export -f tidy_repo

find . -maxdepth 2 -type f -name "go.mod" -print0 |
  xargs -0 -n 1 -P "$MAX_JOBS" bash -c 'tidy_repo "$1"' _