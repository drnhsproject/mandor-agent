#!/usr/bin/env bash
# Safely clean up mandor-agent delegate worktrees, adapter state files, and optional merged branches.
# Usage: cleanup.sh [--slug <slug>] [--apply] [--force] [--delete-branches]
# Defaults to dry-run mode (prints planned actions without deleting anything).
set -euo pipefail

STATE_DIR="${DELEGATE_STATE_DIR:-${HOME}/.local/state/mandor-agent}"
SLUG=""
APPLY=0
FORCE=0
DELETE_BRANCHES=0

die() { echo "cleanup error: $*" >&2; exit 1; }

validate_name() {
  local name=${1:-}
  case "$name" in
    ''|.|..|-*|*[!A-Za-z0-9._-]*) die "invalid name '$name'" ;;
  esac
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --slug)
      [ "$#" -ge 2 ] || die "--slug requires a value"
      SLUG=$2
      validate_name "$SLUG"
      shift 2
      ;;
    --slug=*)
      SLUG=${1#--slug=}
      validate_name "$SLUG"
      shift
      ;;
    --apply)
      APPLY=1
      shift
      ;;
    --force)
      FORCE=1
      shift
      ;;
    --delete-branches)
      DELETE_BRANCHES=1
      shift
      ;;
    -h|--help)
      echo "Usage: cleanup.sh [--slug <slug>] [--apply] [--force] [--delete-branches]"
      exit 0
      ;;
    *)
      die "unknown option '$1'"
      ;;
  esac
done

git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "not inside a git repository"

main_root=$(git rev-parse --show-toplevel)
mode="DRY-RUN"
[ "$APPLY" -eq 1 ] && mode="APPLY"

# Parse `git worktree list --porcelain` safely under bash 3.2.
wt_path=""
wt_branch=""
found=0
removed=0
skipped=0
branches_to_delete=()

process_worktree() {
  local p=$1 b=$2
  [ -n "$p" ] || return 0
  [ "$p" = "$main_root" ] && return 0
  if [ -n "$SLUG" ]; then
    case "$b" in
      "refs/heads/delegate/${SLUG}"|"refs/heads/delegate/${SLUG}-"*) ;;
      *) return 0 ;;
    esac
  else
    case "$b" in
      refs/heads/delegate/*) ;;
      *) return 0 ;;
    esac
  fi
  found=$((found + 1))

  local short_branch="${b#refs/heads/}"
  local name="${short_branch#delegate/}"
  local dirty=""
  if [ -d "$p" ]; then
    dirty=$(git -C "$p" status --porcelain 2>/dev/null || true)
  fi

  if [ -n "$dirty" ] && [ "$FORCE" -ne 1 ]; then
    echo "[$mode] SKIP dirty worktree: $p ($short_branch) — use --force to remove"
    skipped=$((skipped + 1))
    return 0
  fi

  if [ "$APPLY" -eq 1 ]; then
    if [ "$FORCE" -eq 1 ]; then
      git worktree remove --force "$p" || die "failed to remove worktree '$p'"
    else
      git worktree remove "$p" || die "failed to remove worktree '$p'"
    fi
    echo "[APPLY] REMOVED worktree: $p ($short_branch)"
    rm -f "$STATE_DIR/${name}.wt" "$STATE_DIR/${name}.hash"
    echo "[APPLY] REMOVED state: $STATE_DIR/${name}.{wt,hash} (if present)"
    removed=$((removed + 1))
    if [ "$DELETE_BRANCHES" -eq 1 ]; then
      branches_to_delete+=("$short_branch")
    fi
  else
    echo "[DRY-RUN] WOULD remove worktree: $p ($short_branch)"
    echo "[DRY-RUN] WOULD remove state: $STATE_DIR/${name}.{wt,hash}"
    if [ "$DELETE_BRANCHES" -eq 1 ]; then
      echo "[DRY-RUN] WOULD delete branch (safe -d): $short_branch"
    fi
  fi
}

while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in
    "worktree "*)
      process_worktree "$wt_path" "$wt_branch"
      wt_path="${line#worktree }"
      wt_branch=""
      ;;
    "branch "*)
      wt_branch="${line#branch }"
      ;;
    "")
      process_worktree "$wt_path" "$wt_branch"
      wt_path=""
      wt_branch=""
      ;;
  esac
done < <(git worktree list --porcelain; echo)

if [ "$APPLY" -eq 1 ] && [ "$DELETE_BRANCHES" -eq 1 ] && [ "${#branches_to_delete[@]}" -gt 0 ]; then
  for br in "${branches_to_delete[@]}"; do
    if git branch -d "$br" >/dev/null 2>&1; then
      echo "[APPLY] DELETED branch: $br"
    else
      echo "[APPLY] SKIP unmerged branch: $br (git branch -d refused; kept safe)"
    fi
  done
fi

echo "SUMMARY: mode=$mode found=$found removed=$removed skipped=$skipped"
