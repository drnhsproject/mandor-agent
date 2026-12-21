#!/usr/bin/env bash
# Dependency-free mock-CLI tests for mandor-agent scripts.
# Written to run cleanly on both bash 5+ and macOS /bin/bash 3.2.
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
BACKEND_SH="$REPO_ROOT/skills/mandor-agent/scripts/backend.sh"
WATCH_SH="$REPO_ROOT/skills/mandor-agent/scripts/watch.sh"
CLEANUP_SH="$REPO_ROOT/skills/mandor-agent/scripts/cleanup.sh"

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

BASH_BIN="${BASH_BIN:-/bin/bash}"
[ -x "$BASH_BIN" ] || BASH_BIN=bash

run_detect() {
  local bin_dir="$TMP_ROOT/detect-bin"
  rm -rf "$bin_dir"
  mkdir -p "$bin_dir"
  # No system dirs on PATH: a host tmux (/usr/bin/tmux on Ubuntu) must stay invisible.
  local c
  for c in bash cat tr awk; do ln -s "$(command -v "$c")" "$bin_dir/$c"; done
  local cfg="$TMP_ROOT/empty-config.json"
  echo '{}' > "$cfg"

  local out rc=0
  out=$(env -i PATH="$bin_dir" HOME="$TMP_ROOT" DELEGATE_CONFIG="$cfg" \
    HC_TERMINAL_ID="fake-hc" "$BASH_BIN" "$BACKEND_SH" detect 2>&1) || rc=$?
  assert_eq "detect fallback when HC_TERMINAL_ID set without hc CLI (exit)" "0" "$rc"
  assert_eq "detect fallback when HC_TERMINAL_ID set without hc CLI (val)" "shell" "$out"

  rc=0
  out=$(env -i PATH="$bin_dir" HOME="$TMP_ROOT" DELEGATE_CONFIG="$cfg" \
    HERDR_ENV="1" "$BASH_BIN" "$BACKEND_SH" detect 2>&1) || rc=$?
  assert_eq "detect fallback when HERDR_ENV=1 without herdr CLI (exit)" "0" "$rc"
  assert_eq "detect fallback when HERDR_ENV=1 without herdr CLI (val)" "shell" "$out"

  make_shim "$bin_dir" "tmux" 'exit 0'
  rc=0
  out=$(env -i PATH="$bin_dir" HOME="$TMP_ROOT" DELEGATE_CONFIG="$cfg" \
    HC_TERMINAL_ID="fake-hc" "$BASH_BIN" "$BACKEND_SH" detect 2>&1) || rc=$?
  assert_eq "detect falls back to tmux when hc missing" "tmux" "$out"

  make_shim "$bin_dir" "herdr" 'exit 0'
  rc=0
  out=$(env -i PATH="$bin_dir" HOME="$TMP_ROOT" DELEGATE_CONFIG="$cfg" \
    HERDR_ENV="1" "$BASH_BIN" "$BACKEND_SH" detect 2>&1) || rc=$?
  assert_eq "detect selects herdr when HERDR_ENV=1 and CLI present" "herdr" "$out"

  make_shim "$bin_dir" "hc" 'exit 0'
  rc=0
  out=$(env -i PATH="$bin_dir" HOME="$TMP_ROOT" DELEGATE_CONFIG="$cfg" \
    HC_TERMINAL_ID="fake-hc" HERDR_ENV="1" "$BASH_BIN" "$BACKEND_SH" detect 2>&1) || rc=$?
  assert_eq "detect prefers hc over herdr when both present" "hc" "$out"
}

run_json() {
  local bin_dir="$TMP_ROOT/json-bin"
  rm -rf "$bin_dir"
  mkdir -p "$bin_dir"

  # Envelope shape recorded from herdr 0.9.5, plus nested decoy keys.
  make_shim "$bin_dir" "herdr" '
case "$1:$2" in
  pane:current)
    printf "{\"id\":\"cli:pane:current\",\"result\":{\"pane\":{\"meta\":{\"pane_id\":\"p-nested\"},\"pane_id\":\"p-top\"}}}\n"
    ;;
  agent:get)
    printf "{\"id\":\"cli:agent:get\",\"result\":{\"agent\":{\"agent_session\":{\"agent_status\":\"idle\",\"state_change_seq\":99},\"agent_status\":\"working\",\"state_change_seq\":42}}}\n"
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

  # Reversed key order: nested status object appears before top-level state.
  make_shim "$sed_bin" "hc" 'printf "{\"status\":{\"state\":\"blocked\",\"status_ms\":456},\"state\":\"running\",\"status_ms\":999}\n"'
  rc=0
  out=$(env -i PATH="$sed_bin" HOME="$TMP_ROOT" DELEGATE_BACKEND="hc" \
    "$BASH_BIN" "$BACKEND_SH" status w1 2>&1) || rc=$?
  assert_eq "hc status via fallback handles reversed key order (exit)" "0" "$rc"
  assert_eq "hc status via fallback scopes nested status.state and status_ms" "blocked 456" "$out"

  make_shim "$sed_bin" "herdr" 'printf "{\"id\":\"cli:agent:get\",\"result\":{\"agent\":{\"agent_session\":{\"agent_status\":\"idle\",\"state_change_seq\":99},\"agent_status\":\"working\",\"state_change_seq\":42}}}\n"'
  out=$(env -i PATH="$sed_bin" HOME="$TMP_ROOT" DELEGATE_BACKEND="herdr" \
    "$BASH_BIN" "$BACKEND_SH" status w1 2>&1)
  assert_eq "herdr status via fallback picks top-level numeric seq over nested duplicate" "working 42" "$out"
  make_shim "$sed_bin" "herdr" 'printf "{\"id\":\"cli:pane:current\",\"result\":{\"pane\":{\"meta\":{\"pane_id\":\"p-nested\"},\"pane_id\":\"p-top\"}}}\\n"'
  out=$(env -i PATH="$sed_bin" HOME="$TMP_ROOT" DELEGATE_BACKEND="herdr" \
    "$BASH_BIN" "$BACKEND_SH" self-id 2>&1)
  assert_eq "herdr self-id via fallback reads three-segment path" "p-top" "$out"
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
    "$BASH_BIN" "$BACKEND_SH" start w-bad1 "$wt" fakeworker -- --permission-mode acceptEdits
  assert_nonzero "shell_start rejects accept-edits" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" start w-bad2 "$wt" fakeworker -- --mode accept-edits
  assert_nonzero "shell_start rejects manual" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" start w-bad3 "$wt" fakeworker -- --permission-mode manual
  assert_nonzero "shell_start rejects plan" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" start w-bad4 "$wt" fakeworker -- --mode plan
  assert_nonzero "shell_start rejects --permission-mode=acceptEdits" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" start w-bad5 "$wt" fakeworker -- --permission-mode=acceptEdits
  assert_nonzero "shell_start rejects --mode=manual" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" start w-bad6 "$wt" fakeworker -- --mode=manual
  assert_nonzero "shell_start rejects --mode=plan" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" start w-bad7 "$wt" fakeworker -- --mode=plan
  assert_nonzero "shell_start rejects path traversal name" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" start "../escape" "$wt" fakeworker
  assert_nonzero "shell_start rejects dotdot name" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" start ".." "$wt" fakeworker
  assert_nonzero "shell_start rejects leading-dash name" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" start "-bad" "$wt" fakeworker
  assert_nonzero "shell_close rejects path traversal name" \
    env DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" close "../escape"

  local out
  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" start w-missing "$wt" nonexistent-worker-cli 2>&1)
  assert_nonzero "shell_prompt fails synchronously when worker binary missing" \
    env PATH="$bin_dir:/usr/bin:/bin" DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" prompt w-missing "Read .delegate/brief.md and do it."

  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" start w-ok "$wt" fakeworker -- --approval-mode write 2>&1)
  assert_eq "shell_start allows omp write mode" "w-ok" "$out"

  local rc=0
  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" prompt w-ok "Read .delegate/brief.md and do it." 2>&1) || rc=$?
  assert_eq "shell_prompt runs cleanly under BASH_BIN (exit)" "0" "$rc"

  sleep 0.2
  rc=0
  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" status w-ok 2>&1) || rc=$?
  assert_eq "shell_status returns working 1 while PID alive" "working 1" "$out"

  env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" close w-ok >/dev/null 2>&1

  # Child process cleanup: worker spawns a child; shell_close terminates both.
  local child_pid_file="$TMP_ROOT/child.pid"
  cat > "$bin_dir/childworker" <<EOF
#!/usr/bin/env bash
sleep 30 &
echo \$! > "$child_pid_file"
wait
EOF
  chmod +x "$bin_dir/childworker"
  rm -f "$child_pid_file"
  env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" start w-tree "$wt" childworker >/dev/null
  env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" prompt w-tree "hi"
  local i=0
  while [ ! -s "$child_pid_file" ] && [ "$i" -lt 30 ]; do
    sleep 0.1
    i=$((i + 1))
  done
  local wpid cpid
  wpid=$(cat "$wt/.delegate/worker.pid" 2>/dev/null || true)
  cpid=$(cat "$child_pid_file" 2>/dev/null || true)
  env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=shell DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" close w-tree >/dev/null 2>&1
  sleep 0.2
  if [ -n "$wpid" ] && [ -n "$cpid" ] && ! kill -0 "$wpid" 2>/dev/null && ! kill -0 "$cpid" 2>/dev/null; then
    echo "PASS: shell_close terminates worker and child process group"
    PASS=$((PASS + 1))
  else
    echo "FAIL: shell_close terminates worker and child process group (wpid=$wpid cpid=$cpid)" >&2
    [ -n "$cpid" ] && kill "$cpid" 2>/dev/null || true
    FAIL=$((FAIL + 1))
  fi
}

run_tmux() {
  local bin_dir="$TMP_ROOT/tmux-bin"
  local state_dir="$TMP_ROOT/tmux-state"
  local pane_file="$TMP_ROOT/tmux-pane.txt"
  rm -rf "$bin_dir" "$state_dir"
  mkdir -p "$bin_dir" "$state_dir"
  echo "frame-1" > "$pane_file"

  local tmux_log="$TMP_ROOT/tmux.log"
  : > "$tmux_log"
  make_shim "$bin_dir" "tmux" "
echo \"\$*\" >> \"$tmux_log\"
case \"\$1\" in
  has-session) exit 0 ;;
  new-window) exit 0 ;;
  set-window-option) exit 0 ;;
  list-panes) echo \"0\" ;;
  capture-pane) cat \"$pane_file\" ;;
  kill-window) exit 0 ;;
  *) exit 0 ;;
esac"

  local out
  assert_nonzero "tmux_start rejects colon in name" \
    env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" start "bad:name" "$TMP_ROOT" fakeworker
  assert_nonzero "tmux_prompt rejects colon in name" \
    env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" prompt "bad:name" "hi"
  assert_nonzero "tmux_read rejects colon in name" \
    env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" read "bad:name"
  assert_nonzero "tmux_keys rejects colon in name" \
    env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" keys "bad:name" Enter

  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" start tw1 "$TMP_ROOT" fakeworker 2>&1)
  assert_eq "tmux_start returns worker name" "tw1" "$out"
  if grep -q "set-window-option.*remain-on-exit on" "$tmux_log"; then
    echo "PASS: tmux_start enables remain-on-exit on"
    PASS=$((PASS + 1))
  else
    echo "FAIL: tmux_start enables remain-on-exit on" >&2
    FAIL=$((FAIL + 1))
  fi

  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" status tw1 2>&1)
  assert_eq "tmux_status first poll reports working 1" "working 1" "$out"

  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" status tw1 2>&1)
  assert_eq "tmux_status unchanged output reports idle 1" "idle 1" "$out"

  echo "frame-2" > "$pane_file"
  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" status tw1 2>&1)
  assert_eq "tmux_status changed output reports working 1" "working 1" "$out"

  env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" close tw1 >/dev/null 2>&1
  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux TMUX_PANE="%3" \
    "$BASH_BIN" "$BACKEND_SH" self-id 2>&1)
  env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux \
    "$BASH_BIN" "$BACKEND_SH" prompt "$out" "delegate x-t1 BLOCKED" >/dev/null 2>&1 || true
  if grep -q "send-keys -t %3 -l -- delegate x-t1 BLOCKED" "$tmux_log"; then
    echo "PASS: tmux push reaches the coordinator id from self-id"
    PASS=$((PASS + 1))
  else
    echo "FAIL: tmux push reaches the coordinator id from self-id" >&2
    FAIL=$((FAIL + 1))
  fi
  assert_nonzero "tmux self-id fails outside tmux" \
    env -u TMUX -u TMUX_PANE PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux "$BASH_BIN" "$BACKEND_SH" self-id
  assert_nonzero "tmux_status rejects path traversal name" \
    env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_STATE_DIR="$state_dir" \
    "$BASH_BIN" "$BACKEND_SH" status "../escape"
  if [ -e "$state_dir/tw1.hash" ]; then
    echo "FAIL: tmux_close removes hash file" >&2
    FAIL=$((FAIL + 1))
  else
    echo "PASS: tmux_close removes hash file"
    PASS=$((PASS + 1))
  fi
}

run_hc() {
  local bin_dir="$TMP_ROOT/hc-bin"
  rm -rf "$bin_dir"
  mkdir -p "$bin_dir"
  make_shim "$bin_dir" "hc" '
case "$1" in
  get)
    if [ "$2" = "existing" ]; then
      printf "{\"state\":\"running\",\"status\":{\"state\":\"working\",\"status_ms\":10}}\n"
      exit 0
    fi
    exit 1 ;;
  run) exit 0 ;;
  *) exit 1 ;;
esac'
  assert_nonzero "hc_start rejects invalid name" \
    env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=hc \
    "$BASH_BIN" "$BACKEND_SH" start "bad:name" "$TMP_ROOT" fakeworker
  assert_nonzero "hc_start rejects duplicate live worker" \
    env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=hc \
    "$BASH_BIN" "$BACKEND_SH" start "existing" "$TMP_ROOT" fakeworker
  local out
  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=hc \
    "$BASH_BIN" "$BACKEND_SH" start "fresh-1" "$TMP_ROOT" fakeworker 2>&1)
  assert_eq "hc_start starts new worker" "fresh-1" "$out"
}

run_herdr() {
  local bin_dir="$TMP_ROOT/herdr-bin"
  rm -rf "$bin_dir"
  mkdir -p "$bin_dir"
  make_shim "$bin_dir" "herdr" 'exit 0'
  assert_nonzero "herdr_start rejects invalid name" \
    env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=herdr \
    "$BASH_BIN" "$BACKEND_SH" start "bad:name" "$TMP_ROOT" fakeworker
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
  out=$("$BASH_BIN" "$fake_scripts/watch.sh" a1 "$report" 5 5 1 1)
  assert_eq "watch.sh detects REPORT" "REPORT" "$out"

  # REPORT stability: growing report waits until size stabilizes across two polls
  printf "READY " > "$report"
  ("$BASH_BIN" -c "sleep 0.4; printf 'abc1234\n' >> \"$report\"") &
  out=$("$BASH_BIN" "$fake_scripts/watch.sh" a1 "$report" 5 5 1 1)
  wait || true
  assert_eq "watch.sh detects REPORT after size stabilizes" "REPORT" "$out"

  # BLOCKED case
  rm -f "$report"
  echo "blocked" > "$mode_file"
  out=$("$BASH_BIN" "$fake_scripts/watch.sh" a1 "$report" 5 5 1 1)
  assert_eq "watch.sh detects BLOCKED seq" "BLOCKED 7" "$out"

  # SKIP_BLOCKED ignores already-reported seq and hits TIMEOUT
  out=$(SKIP_BLOCKED=7 "$BASH_BIN" "$fake_scripts/watch.sh" a1 "$report" 5 1 1 1)
  assert_eq "watch.sh skips already-reported BLOCKED seq" "TIMEOUT" "$out"

  # STUCK case
  echo "idle" > "$mode_file"
  out=$("$BASH_BIN" "$fake_scripts/watch.sh" a1 "$report" 1 5 1 1)
  assert_eq "watch.sh detects STUCK" "STUCK" "$out"

  # GONE case
  echo "gone" > "$mode_file"
  out=$("$BASH_BIN" "$fake_scripts/watch.sh" a1 "$report" 5 10 1 1)
  assert_eq "watch.sh detects GONE" "GONE" "$out"

  # TIMEOUT case
  echo "working" > "$mode_file"
  out=$("$BASH_BIN" "$fake_scripts/watch.sh" a1 "$report" 5 1 1 1)
  assert_eq "watch.sh detects TIMEOUT" "TIMEOUT" "$out"

  # Invalid numeric arguments rejected
  assert_nonzero "watch.sh rejects non-positive poll" \
    "$BASH_BIN" "$fake_scripts/watch.sh" a1 "$report" 5 5 0 1
  assert_nonzero "watch.sh rejects multi-zero poll" \
    "$BASH_BIN" "$fake_scripts/watch.sh" a1 "$report" 5 1 00 1
  assert_nonzero "watch.sh rejects non-numeric stuck_s" \
    "$BASH_BIN" "$fake_scripts/watch.sh" a1 "$report" abc 5 1 1
  assert_nonzero "watch.sh rejects non-positive max_s" \
    "$BASH_BIN" "$fake_scripts/watch.sh" a1 "$report" 5 0 1 1
  assert_nonzero "watch.sh rejects non-numeric blocked_s" \
    "$BASH_BIN" "$fake_scripts/watch.sh" a1 "$report" 5 5 1 xyz
}

run_cleanup() {
  local repo="$TMP_ROOT/cleanup-repo"
  local state_dir="$TMP_ROOT/cleanup-state"
  local wt_clean="$TMP_ROOT/cleanup-wt-clean"
  local wt_dirty="$TMP_ROOT/cleanup-wt-dirty"
  rm -rf "$repo" "$state_dir" "$wt_clean" "$wt_dirty"
  mkdir -p "$repo" "$state_dir"

  assert_nonzero "cleanup.sh rejects leading-dash slug" \
    "$BASH_BIN" "$CLEANUP_SH" --slug "-bad"
  assert_nonzero "cleanup.sh rejects path traversal slug" \
    "$BASH_BIN" "$CLEANUP_SH" --slug "../escape"

  git -C "$repo" init -q
  git -C "$repo" config user.email "test@example.com"
  git -C "$repo" config user.name "Test"
  echo "base" > "$repo/file.txt"
  git -C "$repo" add file.txt
  git -C "$repo" commit -qm "base"

  git -C "$repo" worktree add -q -b delegate/plan1-t1 "$wt_clean" HEAD
  git -C "$repo" worktree add -q -b delegate/plan1-t2 "$wt_dirty" HEAD
  local wt_other="$TMP_ROOT/cleanup-wt-plan10"
  rm -rf "$wt_other"
  git -C "$repo" worktree add -q -b delegate/plan10-t1 "$wt_other" HEAD
  echo "dirty" > "$wt_dirty/untracked.txt"
  echo "$wt_clean" > "$state_dir/plan1-t1.wt"
  echo "1:1" > "$state_dir/plan1-t1.hash"
  echo "$wt_dirty" > "$state_dir/plan1-t2.wt"

  local out
  out=$(cd "$repo" && DELEGATE_STATE_DIR="$state_dir" "$BASH_BIN" "$CLEANUP_SH" --slug plan1 2>&1)
  if [ -d "$wt_clean" ] && [ -f "$state_dir/plan1-t1.wt" ] && echo "$out" | grep -q "DRY-RUN" && ! echo "$out" | grep -q "plan10-t1"; then
    echo "PASS: cleanup.sh defaults to dry-run without deleting or matching plan10"
    PASS=$((PASS + 1))
  else
    echo "FAIL: cleanup.sh defaults to dry-run without deleting or matching plan10 ($out)" >&2
    FAIL=$((FAIL + 1))
  fi

  out=$(cd "$repo" && DELEGATE_STATE_DIR="$state_dir" "$BASH_BIN" "$CLEANUP_SH" --slug plan1 --apply --delete-branches 2>&1)
  if [ ! -d "$wt_clean" ] && [ ! -e "$state_dir/plan1-t1.wt" ] && [ ! -e "$state_dir/plan1-t1.hash" ]; then
    echo "PASS: cleanup.sh --apply removes clean worktree and state files"
    PASS=$((PASS + 1))
  else
    echo "FAIL: cleanup.sh --apply removes clean worktree and state files ($out)" >&2
    FAIL=$((FAIL + 1))
  fi

  if [ -d "$wt_dirty" ] && [ -f "$state_dir/plan1-t2.wt" ] && echo "$out" | grep -q "SKIP dirty"; then
    echo "PASS: cleanup.sh skips dirty worktree without --force"
    PASS=$((PASS + 1))
  else
    echo "FAIL: cleanup.sh skips dirty worktree without --force ($out)" >&2
    FAIL=$((FAIL + 1))
  fi

  if ! git -C "$repo" show-ref --verify --quiet refs/heads/delegate/plan1-t1; then
    echo "PASS: cleanup.sh --delete-branches deletes merged branch"
    PASS=$((PASS + 1))
  else
    echo "FAIL: cleanup.sh --delete-branches deletes merged branch" >&2
    FAIL=$((FAIL + 1))
  fi

  out=$(cd "$repo" && DELEGATE_STATE_DIR="$state_dir" "$BASH_BIN" "$CLEANUP_SH" --slug plan1 --apply --force 2>&1)
  if [ ! -d "$wt_dirty" ] && [ ! -e "$state_dir/plan1-t2.wt" ] && [ -d "$wt_other" ]; then
    echo "PASS: cleanup.sh --force removes dirty worktree and state without touching plan10"
    PASS=$((PASS + 1))
  else
    echo "FAIL: cleanup.sh --force removes dirty worktree and state without touching plan10 ($out)" >&2
    FAIL=$((FAIL + 1))
  fi
}

run_cleanup_owned() {
  local repo="$TMP_ROOT/owned-repo" out
  git init -q "$repo"
  git -C "$repo" config user.email "test@example.com"
  git -C "$repo" config user.name "Test"
  git -C "$repo" commit -qm base --allow-empty
  local b
  for b in auth-t1 auth-t2 auth-t3 auth-refresh-t1; do
    git -C "$repo" worktree add -q -b "delegate/$b" "$TMP_ROOT/owned-$b" HEAD
  done
  mkdir "$TMP_ROOT/owned-auth-t1/.delegate"
  echo r > "$TMP_ROOT/owned-auth-t1/.delegate/report.md"
  echo '{"model": "p/m"}' > "$TMP_ROOT/owned-auth-t1/opencode.json"
  echo '{"model": "p/m", "x": 1}' > "$TMP_ROOT/owned-auth-t2/opencode.json"
  mkdir "$TMP_ROOT/owned-auth-t3/.delegate"
  echo w > "$TMP_ROOT/owned-auth-t3/work.txt"

  out=$(cd "$repo" && DELEGATE_STATE_DIR="$TMP_ROOT/owned-state" "$BASH_BIN" "$CLEANUP_SH" --slug auth --apply 2>&1)
  assert_eq "cleanup.sh removes worktree holding only skill-owned files" "gone" \
    "$([ -d "$TMP_ROOT/owned-auth-t1" ] && echo kept || echo gone)"
  assert_eq "cleanup.sh keeps a hand-edited opencode.json" "kept" \
    "$([ -d "$TMP_ROOT/owned-auth-t2" ] && echo kept || echo gone)"
  assert_eq "cleanup.sh keeps uncommitted work beside .delegate" "kept" \
    "$([ -d "$TMP_ROOT/owned-auth-t3" ] && echo kept || echo gone)"
  assert_eq "cleanup.sh --slug auth leaves auth-refresh alone" "kept" \
    "$([ -d "$TMP_ROOT/owned-auth-refresh-t1" ] && echo kept || echo gone)"
}

run_tmux_ready() {
  local bin_dir="$TMP_ROOT/ready-bin" polls="$TMP_ROOT/ready-polls" out
  : > "$polls"
  make_shim "$bin_dir" "tmux" "
case \"\$1\" in
  capture-pane)
    echo x >> \"$polls\"
    [ \"\$(wc -l < \"$polls\")\" -gt 2 ] && echo 'ready>'
    exit 0 ;;
  *) exit 0 ;;
esac"
  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux "$BASH_BIN" "$BACKEND_SH" start tw9 "$TMP_ROOT" fakeworker 2>&1)
  assert_eq "tmux_start waits past a blank boot screen" "tw9 6" "$out $(wc -l < "$polls" | tr -d ' ')"

  out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=tmux DELEGATE_TMUX_READY_S=1 \
    "$BASH_BIN" "$BACKEND_SH" start tw10 "$TMP_ROOT" fakeworker 2>&1 >/dev/null)
  assert_eq "tmux_start warns when the screen never settles" \
    "backend warning: worker screen not settled after 1s; read it before prompting" "$out"
}

run_herdr_dialog() {
  local bin_dir="$TMP_ROOT/dialog-bin" log="$TMP_ROOT/dialog.log" code out rc
  for code in agent_not_ready agent_name_taken; do
    : > "$log"
    make_shim "$bin_dir" "herdr" "
echo \"\$*\" >> \"$log\"
case \"\$1:\$2\" in
  pane:split) echo '{\"result\":{\"pane\":{\"pane_id\":\"w1:p9\"}}}' ;;
  agent:start) echo '{\"error\":{\"code\":\"$code\"}}' >&2; exit 1 ;;
esac"
    rc=0
    out=$(env PATH="$bin_dir:$PATH" DELEGATE_BACKEND=herdr \
      "$BASH_BIN" "$BACKEND_SH" start hw1 "$TMP_ROOT" claude -- --model x 2>/dev/null) || rc=$?
    if grep -q "^pane close w1:p9" "$log"; then out="$out closed"; else out="$out open"; fi
    if [ "$code" = agent_not_ready ]; then
      assert_eq "herdr_start keeps the pane for a startup dialog" "2 w1:p9 open" "$rc $out"
    else
      assert_eq "herdr_start closes the pane on other failures" "1  closed" "$rc $out"
    fi
  done
}

groups=("$@")
if [ "${#groups[@]}" -eq 0 ]; then
  groups=(detect json shell tmux hc herdr watch cleanup)
fi

for g in "${groups[@]}"; do
  case "$g" in
    detect) run_detect ;;
    json) run_json ;;
    shell) run_shell ;;
    tmux) run_tmux; run_tmux_ready ;;
    hc) run_hc ;;
    herdr) run_herdr; run_herdr_dialog ;;
    watch) run_watch ;;
    cleanup) run_cleanup; run_cleanup_owned ;;
    *) echo "Unknown test group: $g" >&2; exit 2 ;;
  esac
done

echo "SUMMARY: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
