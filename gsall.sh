#!/usr/bin/env bash
#
# gsall.sh — Show all immediate child repositories in a compact branch comparison table.
#
# Usage:
#   ./gsall.sh [--fetch] [root]
#
# Options:
#   --fetch     Refresh and prune remote references in parallel before comparing.
#   -h, --help  Show this help message.
#
# Configuration:
#   MAX_JOBS    Maximum number of parallel fetch jobs (default: 8).
#
# Remote references are cached unless --fetch is used.
#
set -u

MAX_JOBS=5

fetch_repo() {
  local d="$1"
  local fail_file="$2"
  local name="${d%/}"
  name="${name##*/}"

  if ! GIT_TERMINAL_PROMPT=0 git -C "$d" fetch --all --prune --quiet 2>/dev/null; then
    printf '%s\n' "WARNING: $name: fetch failed; showing cached references." >&2
    printf '%s\n' "$name" >> "$fail_file"
  fi
}

export -f fetch_repo

main() {
  local root="." refresh=0 root_given=0 had_errors=0 arg
  for arg in "$@"; do
    case "$arg" in
      --fetch) refresh=1 ;;
      -h|--help)
        printf '%s\n' 'Usage: gsall.sh [--fetch] [root]'
        printf '%s\n' 'Use --fetch to refresh and prune remote references before comparing.'
        return 0
        ;;
      *)
        if (( root_given )); then
          printf '%s\n' 'Usage: gsall.sh [--fetch] [root]' >&2
          return 2
        fi
        root="$arg"
        root_given=1
        ;;
    esac
  done

  if [[ ! -d "$root" ]]; then
    printf '%s\n' "Directory not found: $root" >&2
    return 2
  fi

  shopt -s nullglob
  local -a subdirs=("$root"/*/)
  shopt -u nullglob

  # Collect valid git repositories once
  local -a repos=()
  local d
  for d in "${subdirs[@]}"; do
    [[ -e "${d}.git" ]] || continue
    git -C "$d" rev-parse --git-dir >/dev/null 2>&1 || continue
    repos+=("$d")
  done

  if (( ${#repos[@]} == 0 )); then
    printf '%s\n' "No git repositories found directly inside: $root"
    return 0
  fi

  # Run --fetch in parallel and record any failures in a temp file
  local -A failed_fetches=()
  if (( refresh )); then
    local fail_file
    fail_file="$(mktemp)"
    trap 'rm -f "$fail_file"' RETURN

    printf '%s\n' "Refreshing remote references in parallel (max $MAX_JOBS jobs)…" >&2
    printf '%s\0' "${repos[@]}" |
      xargs -0 -n 1 -P "$MAX_JOBS" bash -c 'fetch_repo "$2" "$1"' _ "$fail_file"

    local fname
    while IFS= read -r fname; do
      [[ -n "$fname" ]] || continue
      failed_fetches["$fname"]=1
      had_errors=1
    done < "$fail_file"
  fi

  # Parallel arrays hold plain text so ANSI colors never affect column widths.
  local -a repo_cells=() local_cells=() remote_cells=() sync_cells=() file_cells=() tones=()
  local -a dirty_names=() dirty_details=()
  local -A used_remote=() attention=()

  local name branch current status_out local_ref upstream compare_ref counts
  local remote_ref symbolic label sync_text tone tree_text ref_name
  local ahead behind repo_count=${#repos[@]} first_row fallback=0 fetch_failed

  local blue='' purple='' green='' yellow='' red='' dim='' bold='' reset=''
  if [[ -t 1 && -z "${NO_COLOR+x}" ]]; then
    blue=$'\e[1;34m' purple=$'\e[35m' green=$'\e[32m'
    yellow=$'\e[33m' red=$'\e[31m' dim=$'\e[2m'
    bold=$'\e[1m' reset=$'\e[0m'
  fi

  for d in "${repos[@]}"; do
    name="${d%/}"
    name="${name##*/}"
    fetch_failed=0
    if [[ -n "${failed_fetches[$name]+x}" ]]; then
      fetch_failed=1
      attention["$name"]=1
    fi

    current=$(git -C "$d" branch --show-current)
    if ! status_out=$(git -C "$d" -c color.status=never status --short); then
      tree_text='Read error'
      had_errors=1
      attention["$name"]=1
    elif [[ -n "$status_out" ]]; then
      local -a changed_lines=()
      mapfile -t changed_lines <<< "$status_out"
      tree_text="${#changed_lines[@]} changed"
      dirty_names+=("$name")
      dirty_details+=("$status_out")
      attention["$name"]=1
    else
      tree_text='Clean'
    fi
    (( fetch_failed )) && tree_text+=' / stale'

    used_remote=()
    first_row=1

    # Include detached HEAD and unborn branches rather than implying a match.
    if [[ -z "$current" ]] || ! git -C "$d" rev-parse --verify HEAD >/dev/null 2>&1; then
      label="${current:-detached:$(git -C "$d" rev-parse --short HEAD 2>/dev/null || true)}"
      repo_cells+=("$name")
      local_cells+=("* $label")
      remote_cells+=('—')
      sync_cells+=('No branch comparison')
      file_cells+=("$tree_text")
      tones+=("$yellow")
      attention["$name"]=1
      first_row=0
    fi

    while IFS=$'\t' read -r local_ref upstream; do
      [[ -n "$local_ref" ]] || continue
      branch="${local_ref#refs/heads/}"
      label="  $branch"
      [[ "$branch" == "$current" ]] && label="* $branch"

      compare_ref="$upstream"
      ref_name='—'
      tone="$green"
      sync_text='In sync'

      if [[ -z "$compare_ref" ]]; then
        compare_ref="refs/remotes/origin/$branch"
        if git -C "$d" show-ref --verify --quiet "$compare_ref"; then
          ref_name="origin/$branch ~"
          fallback=1
        else
          compare_ref=''
          sync_text='Local only'
          tone="$yellow"
        fi
      else
        ref_name="${compare_ref#refs/remotes/}"
        if ! git -C "$d" show-ref --verify --quiet "$compare_ref"; then
          compare_ref=''
          sync_text='Upstream gone'
          tone="$yellow"
        fi
      fi

      if [[ -n "$compare_ref" ]]; then
        used_remote["$compare_ref"]=1
        if counts=$(git -C "$d" rev-list --left-right --count "$local_ref...$compare_ref"); then
          read -r ahead behind <<< "$counts"
          if (( ahead && behind )); then
            sync_text="↑$ahead ↓$behind diverged"
            tone="$red"
          elif (( ahead )); then
            sync_text="↑$ahead ahead"
            tone="$yellow"
          elif (( behind )); then
            sync_text="↓$behind behind"
            tone="$yellow"
          fi
        else
          sync_text='Comparison failed'
          tone="$red"
          had_errors=1
        fi
      fi

      [[ "$sync_text" == 'In sync' ]] || attention["$name"]=1
      if (( first_row )); then
        repo_cells+=("$name")
        file_cells+=("$tree_text")
      else
        repo_cells+=('')
        file_cells+=('')
      fi
      local_cells+=("$label")
      remote_cells+=("$ref_name")
      sync_cells+=("$sync_text")
      tones+=("$tone")
      first_row=0
    done < <(git -C "$d" for-each-ref --format='%(refname)%09%(upstream)' refs/heads)

    # Show branches that exist only on a remote, skipping symbolic origin/HEAD.
    while IFS=$'\t' read -r remote_ref symbolic; do
      [[ -n "$remote_ref" && -z "$symbolic" ]] || continue
      [[ -n "${used_remote[$remote_ref]+x}" ]] && continue
      repo_cells+=('')
      local_cells+=('—')
      remote_cells+=("${remote_ref#refs/remotes/}")
      sync_cells+=('Remote only')
      file_cells+=('')
      tones+=("$yellow")
      attention["$name"]=1
    done < <(git -C "$d" for-each-ref --format='%(refname)%09%(symref)' refs/remotes)
  done

  printf '\n'
  printf '%s\n' "${bold}REPOSITORIES${reset}  ${repo_count} total · ${#attention[@]} need attention"
  if (( refresh && ! had_errors )); then
    printf '%s\n' "${dim}Remote references refreshed · * current branch${reset}"
  elif (( refresh )); then
    printf '%s\n' "${dim}Refresh/check errors reported above · * current branch${reset}"
  else
    printf '%s\n' "${dim}Cached remote references · use --fetch to refresh · * current branch${reset}"
  fi
  printf '\n'

  # Measure visible content, then fit the table to the available terminal width.
  local -a headers=('REPOSITORY' 'LOCAL BRANCH' 'REMOTE / UPSTREAM' 'SYNC' 'FILES')
  local -a widths=(10 12 17 8 5)
  local -a minimums=(10 12 17 8 5)
  local -a values=() cell_colors=()
  local i j value available=${COLUMNS:-120} total=16 rule left joint right
  local row_count=${#repo_cells[@]}
  (( available > 0 )) || available=120

  for (( i=0; i<row_count; i++ )); do
    values=("${repo_cells[$i]}" "${local_cells[$i]}" "${remote_cells[$i]}" "${sync_cells[$i]}" "${file_cells[$i]}")
    for (( j=0; j<5; j++ )); do
      (( ${#values[$j]} > widths[$j] )) && widths[$j]=${#values[$j]}
    done
  done
  for (( j=0; j<5; j++ )); do
    (( total += widths[$j] ))
  done

  # Wrap long branch names rather than truncating information.
  while (( total > available )); do
    local widest=-1
    for (( j=0; j<5; j++ )); do
      if (( widths[$j] > minimums[$j] && (widest == -1 || widths[$j] > widths[$widest]) )); then
        widest=$j
      fi
    done
    (( widest >= 0 )) || break
    (( widths[$widest]--, total-- ))
  done

  # Render borders, header, and rows. Rules go above the header, below it,
  # between repositories, and at the bottom.
  local line_index more chunk cell_color should_draw_rule padding
  for (( line_index=-1; line_index<=row_count+1; line_index++ )); do
    should_draw_rule=0
    if (( line_index == -1 || line_index == 1 || line_index == row_count+1 )); then
      should_draw_rule=1
    elif (( line_index > 1 && line_index <= row_count )) && [[ -n "${repo_cells[line_index-1]}" ]]; then
      # First row of a new repository (repository cell is only filled on a repo's first row).
      should_draw_rule=1
    fi

    if (( should_draw_rule )); then
      if (( line_index == -1 )); then
        left='┌' joint='┬' right='┐'
      elif (( line_index == row_count+1 )); then
        left='└' joint='┴' right='┘'
      else
        left='├' joint='┼' right='┤'
      fi
      printf '%s%s' "$dim" "$left"
      for (( j=0; j<5; j++ )); do
        printf -v rule '%*s' $((widths[j]+2)) ''
        printf '%s' "${rule// /─}"
        if (( j == 4 )); then printf '%s' "$right"; else printf '%s' "$joint"; fi
      done
      printf '%s\n' "$reset"
    fi

    (( line_index < 0 || line_index > row_count )) && continue

    if (( line_index == 0 )); then
      values=("${headers[@]}")
      cell_colors=("$bold" "$bold" "$bold" "$bold" "$bold")
    else
      i=$((line_index - 1))
      values=("${repo_cells[$i]}" "${local_cells[$i]}" "${remote_cells[$i]}" "${sync_cells[$i]}" "${file_cells[$i]}")
      cell_color="$green"
      [[ -n "${file_cells[$i]}" && "${file_cells[$i]}" != "Clean" ]] && cell_color="$yellow"
      cell_colors=("$blue" "$purple" "$dim" "${tones[$i]}" "$cell_color")
    fi

    more=1
    while (( more )); do
      more=0
      printf '%s│%s' "$dim" "$reset"
      for (( j=0; j<5; j++ )); do
        value="${values[$j]}"
        chunk="${value:0:${widths[$j]}}"
        values[$j]="${value:${widths[$j]}}"
        [[ -n "${values[$j]}" ]] && more=1
        printf -v padding '%*s' $(( widths[j] - ${#chunk} )) ''
        printf ' %s%s%s%s %s│%s' "${cell_colors[$j]}" "$chunk" "$padding" "$reset" "$dim" "$reset"
      done
      printf '\n'
    done
  done

  (( fallback )) && printf '%s\n' "${dim}~ Same-name origin branch compared; upstream is not configured.${reset}"
  for (( i=0; i<${#dirty_names[@]}; i++ )); do
    printf '\n'
    printf '%s\n' "${yellow}${dirty_names[$i]} · changed files${reset}"
    printf '%s\n' "${dirty_details[$i]}" | sed 's/^/  /'
  done
  printf '\n'
  return "$had_errors"
}

main "$@"