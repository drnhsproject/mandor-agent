#!/usr/bin/env bash
# Dependency-free mock-CLI tests for mandor-agent scripts.
# Written to run cleanly on both bash 5+ and macOS /bin/bash 3.2.
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
BACKEND_SH="$REPO_ROOT/skills/mandor-agent/scripts/backend.sh"
WATCH_SH="$REPO_ROOT/skills/mandor-agent/scripts/watch.sh"

PASS=0
FAIL=0
TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mandor-agent-test.XXXXXX")
trap 'rm -rf "$TMP_ROOT"' EXIT

assert_eq() {
  local label=$1 expected=$2 actual=$3
  if [ "$expected" = "$actual" ]; then
    echo "PASS: $label"
    PASS=$((PASS + 1))
  else
    echo "FAIL: $label (expected '$expected', got '$actual')" >&2
    FAIL=$((FAIL + 1))
  fi
}

assert_nonzero() {
  local label=$1
  shift
  if "$@" >/dev/null 2>&1; then
    echo "FAIL: $label (expected non-zero exit)" >&2
    FAIL=$((FAIL + 1))
  else
    echo "PASS: $label"
    PASS=$((PASS + 1))
  fi
}

make_shim() {
  local dir=$1 name=$2 body=$3
  mkdir -p "$dir"
  printf '#!/usr/bin/env bash\n%s\n' "$body" > "$dir/$name"
  chmod +x "$dir/$name"
}

BASH_BIN=/bin/bash
[ -x "$BASH_BIN" ] || BASH_BIN=bash

run_detect() {
  local bin_dir="$TMP_ROOT/detect-bin"
  rm -rf "$bin_dir"
  mkdir -p "$bin_dir"
  local cfg="$TMP_ROOT/empty-config.json"
  echo '{}' > "$cfg"

  local out rc=0
  out=$(env -i PATH="$bin_dir:/usr/bin:/bin" HOME="$TMP_ROOT" DELEGATE_CONFIG="$cfg" \
    HC_TERMINAL_ID="fake-hc" "$BASH_BIN" "$BACKEND_SH" detect 2>&1) || rc=$?
  assert_eq "detect fallback when HC_TERMINAL_ID set without hc CLI (exit)" "0" "$rc"
  assert_eq "detect fallback when HC_TERMINAL_ID set without hc CLI (val)" "shell" "$out"

  rc=0
  out=$(env -i PATH="$bin_dir:/usr/bin:/bin" HOME="$TMP_ROOT" DELEGATE_CONFIG="$cfg" \
    HERDR_ENV="1" "$BASH_BIN" "$BACKEND_SH" detect 2>&1) || rc=$?
  assert_eq "detect fallback when HERDR_ENV=1 without herdr CLI (exit)" "0" "$rc"
  assert_eq "detect fallback when HERDR_ENV=1 without herdr CLI (val)" "shell" "$out"

  make_shim "$bin_dir" "tmux" 'exit 0'
  rc=0
  out=$(env -i PATH="$bin_dir:/usr/bin:/bin" HOME="$TMP_ROOT" DELEGATE_CONFIG="$cfg" \
    HC_TERMINAL_ID="fake-hc" "$BASH_BIN" "$BACKEND_SH" detect 2>&1) || rc=$?
  assert_eq "detect falls back to tmux when hc missing" "tmux" "$out"

  make_shim "$bin_dir" "herdr" 'exit 0'
  rc=0
  out=$(env -i PATH="$bin_dir:/usr/bin:/bin" HOME="$TMP_ROOT" DELEGATE_CONFIG="$cfg" \
    HERDR_ENV="1" "$BASH_BIN" "$BACKEND_SH" detect 2>&1) || rc=$?
  assert_eq "detect selects herdr when HERDR_ENV=1 and CLI present" "herdr" "$out"

  make_shim "$bin_dir" "hc" 'exit 0'
  rc=0
  out=$(env -i PATH="$bin_dir:/usr/bin:/bin" HOME="$TMP_ROOT" DELEGATE_CONFIG="$cfg" \
    HC_TERMINAL_ID="fake-hc" HERDR_ENV="1" "$BASH_BIN" "$BACKEND_SH" detect 2>&1) || rc=$?
  assert_eq "detect prefers hc over herdr when both present" "hc" "$out"
}

run_json() {
  local bin_dir="$TMP_ROOT/json-bin"
  rm -rf "$bin_dir"
  mkdir -p "$bin_dir"

  # Mock herdr returning nested object with duplicate pane_id inside child metadata.
  make_shim "$bin_dir" "herdr" '
case "$1:$2" in
  pane:current)
    printf "{\"pane_id\":\"p-top\",\"meta\":{\"pane_id\":\"p-nested\"}}\n"
    ;;
  agent:get)
    printf "{\"agent_status\":\"working\",\"state_change_seq\":42,\"meta\":{\"agent_status\":\"idle\",\"state_change_seq\":99}}\n"
    ;;
  *) exit 1 ;;
esac'

  # Mock hc returning nested status with inner braces and top-level state.
  make_shim "$bin_dir" "hc" '
case "$1" in
  get)
    printf "{\"state\":\"running\",\"status\":{\"meta\":{\"x\":1},\"state\":\"blocked\",\"status_ms\":777},\"turn\":5}\n"
    ;;
  *) exit 1 ;;
esac'

  local out py_bin="$TMP_ROOT/py-only-bin" sed_bin="$TMP_ROOT/sed-only-bin" test_path="$bin_dir:$PATH"
  out=$(env -i PATH="$test_path" HOME="$TMP_ROOT" HERDR_ENV="1" DELEGATE_BACKEND="herdr" \
    "$BASH_BIN" "$BACKEND_SH" self-id 2>&1)
  assert_eq "herdr self-id picks top-level pane_id over duplicate nested key" "p-top" "$out"

  out=$(env -i PATH="$test_path" HOME="$TMP_ROOT" HERDR_ENV="1" DELEGATE_BACKEND="herdr" \
    "$BASH_BIN" "$BACKEND_SH" status w1 2>&1)
  assert_eq "herdr status picks top-level agent_status and seq" "working 42" "$out"

  out=$(env -i PATH="$test_path" HOME="$TMP_ROOT" HC_TERMINAL_ID="t1" DELEGATE_BACKEND="hc" \
    "$BASH_BIN" "$BACKEND_SH" status w1 2>&1)
  assert_eq "hc status parses nested status.state with inner braces" "blocked 777" "$out"

  local cfg="$TMP_ROOT/dup-config.json"
  printf '{"meta":{"backend":"shell"},"backend":"herdr"}\n' > "$cfg"
  out=$(env -i PATH="$test_path" HOME="$TMP_ROOT" DELEGATE_CONFIG="$cfg" \
    "$BASH_BIN" "$BACKEND_SH" detect 2>&1)
  assert_eq "config backend picks top-level key over nested duplicate" "herdr" "$out"

  # Also verify python3 path when jq is absent.
  if command -v python3 >/dev/null 2>&1; then
    rm -rf "$py_bin"
    mkdir -p "$py_bin"
    ln -s "$(command -v python3)" "$py_bin/python3"
    out=$(env -i PATH="$bin_dir:$py_bin:/usr/bin:/bin" HOME="$TMP_ROOT" HC_TERMINAL_ID="t1" DELEGATE_BACKEND="hc" \
      "$BASH_BIN" "$BACKEND_SH" status w1 2>&1)
    assert_eq "hc status via python3 parses nested status.state when jq absent" "blocked 777" "$out"
  fi

  # Verify sed-only fallback (no jq, no python3) handles numbers and nested status.state="finished".
  rm -rf "$sed_bin"
  mkdir -p "$sed_bin"
  local c p
  for c in env sh bash tr sed grep cat head tail awk cksum wc date sleep mkdir rm printf cp chmod dirname; do
    p=$(command -v "$c" 2>/dev/null || true)
    [ -n "$p" ] && ln -sf "$p" "$sed_bin/$c"
  done
  make_shim "$sed_bin" "hc" 'printf "{\"state\":\"running\",\"status\":{\"state\":\"finished\",\"status_ms\":123},\"turn\":7}\n"'
  local rc=0
  out=$(env -i PATH="$sed_bin" HOME="$TMP_ROOT" DELEGATE_BACKEND="hc" \
    "$BASH_BIN" "$BACKEND_SH" status w1 2>&1) || rc=$?
  assert_eq "hc status via sed-only fallback does not treat nested finished as top-level (exit)" "0" "$rc"
  assert_eq "hc status via sed-only fallback parses numeric status_ms" "finished 123" "$out"
}

run_shell() {
  local bin_dir="$TMP_ROOT/shell-bin"
  local state_dir="$TMP_ROOT/shell-state"
  local wt="$TMP_ROOT/shell-wt"
  rm -rf "$bin_dir" "$state_dir" "$wt"
  mkdir -p "$bin_dir" "$state_dir" "$wt"

  make_shim "$bin_dir" "fakeworker" '
echo "started args: $*"
sleep 5
'

  assert_nonzero "shell_start rejects acceptEdits" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" start w-bad1 "$wt" fakeworker -- --permission-mode acceptEdits
  assert_nonzero "shell_start rejects accept-edits" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" start w-bad2 "$wt" fakeworker -- --mode accept-edits
  assert_nonzero "shell_start rejects manual" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" start w-bad3 "$wt" fakeworker -- --permission-mode manual
  assert_nonzero "shell_start rejects plan" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" start w-bad4 "$wt" fakeworker -- --mode plan
  assert_nonzero "shell_start rejects path traversal name" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" start "../escape" "$wt" fakeworker
  assert_nonzero "shell_start rejects dotdot name" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" start ".." "$wt" fakeworker
  assert_nonzero "shell_close rejects path traversal name" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" close "../escape"

  local out
  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" start w-ok "$wt" fakeworker -- --approval-mode write 2>&1)
  assert_eq "shell_start allows omp write mode" "w-ok" "$out"

  local rc=0
  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" prompt w-ok "Read .delegate/brief.md and do it." 2>&1) || rc=$?
  assert_eq "shell_prompt runs cleanly under /bin/bash 3.2 (exit)" "0" "$rc"

  sleep 0.2
  rc=0
  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" status w-ok 2>&1) || rc=$?
  assert_eq "shell_status returns working 1 while PID alive" "working 1" "$out"

  env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" close w-ok >/dev/null 2>&1
}

run_tmux() {
  local bin_dir="$TMP_ROOT/tmux-bin"
  local state_dir="$TMP_ROOT/tmux-state"
  local pane_file="$TMP_ROOT/tmux-pane.txt"
  rm -rf "$bin_dir" "$state_dir"
  mkdir -p "$bin_dir" "$state_dir"
  echo "frame-1" > "$pane_file"

  make_shim "$bin_dir" "tmux" "
case \"\$1\" in
  list-panes) echo \"0\" ;;
  capture-pane) cat \"$pane_file\" ;;
  kill-window) exit 0 ;;
  *) exit 0 ;;
esac"

  local out
  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" status tw1 2>&1)
  assert_eq "tmux_status first poll reports working 1" "working 1" "$out"

  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" status tw1 2>&1)
  assert_eq "tmux_status unchanged output reports idle 1" "idle 1" "$out"

  echo "frame-2" > "$pane_file"
  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" status tw1 2>&1)
  assert_eq "tmux_status changed output reports working 1" "working 1" "$out"

  env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" close tw1 >/dev/null 2>&1
  assert_nonzero "tmux_status rejects path traversal name" \
    env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    /bin/bash "$BACKEND_SH" status "../escape"
  if [ -e "$state_dir/tw1.hash" ]; then
    echo "FAIL: tmux_close removes hash file" >&2
    FAIL=$((FAIL + 1))
  else
    echo "PASS: tmux_close removes hash file"
    PASS=$((PASS + 1))
  fi
}

run_watch() {
  local wdir="$TMP_ROOT/watch-dir"
  local fake_scripts="$TMP_ROOT/watch-scripts"
  local report="$wdir/report.md"
  local mode_file="$wdir/mode.txt"
  rm -rf "$wdir" "$fake_scripts"
  mkdir -p "$wdir" "$fake_scripts"
  cp "$WATCH_SH" "$fake_scripts/watch.sh"

  make_shim "$fake_scripts" "backend.sh" "
if [ \"\$1\" = \"status\" ]; then
  case \"\$(cat \"$mode_file\")\" in
    blocked) echo \"blocked 7\" ;;
    idle) echo \"idle 1\" ;;
    working) echo \"working 1\" ;;
    gone) exit 1 ;;
  esac
fi"

  # REPORT case
  echo "working" > "$mode_file"
  echo "READY abc1234" > "$report"
  local out
  out=$(/bin/bash "$fake_scripts/watch.sh" a1 "$report" 5 5 1 1)
  assert_eq "watch.sh detects REPORT" "REPORT" "$out"

  # BLOCKED case
  rm -f "$report"
  echo "blocked" > "$mode_file"
  out=$(/bin/bash "$fake_scripts/watch.sh" a1 "$report" 5 5 1 1)
  assert_eq "watch.sh detects BLOCKED seq" "BLOCKED 7" "$out"

  # STUCK case
  echo "idle" > "$mode_file"
  out=$(/bin/bash "$fake_scripts/watch.sh" a1 "$report" 1 5 1 1)
  assert_eq "watch.sh detects STUCK" "STUCK" "$out"

  # GONE case
  echo "gone" > "$mode_file"
  out=$(/bin/bash "$fake_scripts/watch.sh" a1 "$report" 5 10 1 1)
  assert_eq "watch.sh detects GONE" "GONE" "$out"

  # TIMEOUT case
  echo "working" > "$mode_file"
  out=$(/bin/bash "$fake_scripts/watch.sh" a1 "$report" 5 1 1 1)
  assert_eq "watch.sh detects TIMEOUT" "TIMEOUT" "$out"

  # Invalid poll rejected
  assert_nonzero "watch.sh rejects non-positive poll" \
    /bin/bash "$fake_scripts/watch.sh" a1 "$report" 5 5 0 1
  assert_nonzero "watch.sh rejects multi-zero poll" \
    /bin/bash "$fake_scripts/watch.sh" a1 "$report" 5 1 00 1
}

groups=("$@")
if [ "${#groups[@]}" -eq 0 ]; then
  groups=(detect json shell tmux watch)
fi

for g in "${groups[@]}"; do
  case "$g" in
    detect) run_detect ;;
    json) run_json ;;
    shell) run_shell ;;
    tmux) run_tmux ;;
    watch) run_watch ;;
    *) echo "Unknown test group: $g" >&2; exit 2 ;;
  esac
done

echo "SUMMARY: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
