#!/usr/bin/env bash
# Unified backend adapter for mandor-agent.
# Supports: detect, self-id, start, prompt, status, read, keys, close.
set -euo pipefail

CONFIG_PATH="${DELEGATE_CONFIG:-${HOME}/.config/mandor-agent/config.json}"
STATE_DIR="${DELEGATE_STATE_DIR:-${HOME}/.local/state/mandor-agent}"

die() { echo "backend error: $*" >&2; exit 1; }

json_get() {
  local key=${1:?json key path} mode=${2:-str}
  local input out
  input=$(cat)
  [ -n "$input" ] || return 0
  if command -v jq >/dev/null 2>&1; then
    if out=$(printf '%s' "$input" | jq -r --arg p "$key" '
      ($p | split(".")) as $parts
      | reduce $parts[] as $k (.; if type == "object" and has($k) then .[$k] else empty end)
      | if . == null then empty else tostring end
    ' 2>/dev/null); then
      printf '%s' "$out"
      return 0
    fi
  fi
  if command -v python3 >/dev/null 2>&1; then
    if out=$(printf '%s' "$input" | python3 -I -c '
import json, sys
try:
    cur = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for part in sys.argv[1].split("."):
    if isinstance(cur, dict) and part in cur:
        cur = cur[part]
    else:
        sys.exit(0)
if cur is None:
    sys.exit(0)
if isinstance(cur, bool):
    print("true" if cur else "false")
else:
    print(cur)
' "$key" 2>/dev/null); then
      printf '%s' "$out"
      return 0
    fi
  fi
  # Fallback when neither jq nor python3 is usable: brace-depth-aware awk, any number of segments.
  printf '%s' "$input" | tr -d '\r\n' | awk -v path="$key" -v mode="$mode" '
    function skip_ws(i) {
      while (substr(s, i, 1) ~ /[ \t]/) i++
      return i
    }
    # s[i] is an opening quote: sets STR, returns the index after the closing quote.
    function read_str(i,    c) {
      STR = ""; i++
      while (i <= n) {
        c = substr(s, i, 1)
        if (c == "\\") { STR = STR substr(s, i + 1, 1); i += 2; continue }
        if (c == "\"") return i + 1
        STR = STR c; i++
      }
      return i
    }
    function skip_value(i,    c, depth) {
      c = substr(s, i, 1)
      if (c == "\"") return read_str(i)
      if (c != "{" && c != "[") {
        while (i <= n && substr(s, i, 1) !~ /[],}]/) i++
        return i
      }
      depth = 0
      while (i <= n) {
        c = substr(s, i, 1)
        if (c == "\"") { i = read_str(i); continue }
        if (c == "{" || c == "[") depth++
        else if (c == "}" || c == "]") depth--
        i++
        if (depth == 0) break
      }
      return i
    }
    # Index of the value of a direct member of the object at i, or 0.
    function member(i, key,    c, found) {
      i = skip_ws(i)
      if (substr(s, i, 1) != "{") return 0
      i++
      while (i <= n) {
        i = skip_ws(i)
        c = substr(s, i, 1)
        if (c == "}") return 0
        if (c != "\"") { i++; continue }
        i = read_str(i); found = STR
        i = skip_ws(i)
        if (substr(s, i, 1) != ":") continue
        i = skip_ws(i + 1)
        if (found == key) return i
        i = skip_value(i)
      }
      return 0
    }
    {
      s = $0; n = length(s); i = 1
      count = split(path, parts, ".")
      for (p = 1; p <= count; p++) {
        i = member(i, parts[p])
        if (i == 0) exit 0
      }
      if (mode == "num") {
        if (match(substr(s, i), /^[0-9]+/)) printf "%s", substr(s, i, RLENGTH)
      } else if (substr(s, i, 1) == "\"") {
        read_str(i); printf "%s", STR
      }
    }
  '
}

read_config_backend() {
  [ -f "$CONFIG_PATH" ] || return 0
  json_get "backend" < "$CONFIG_PATH"
}

validate_backend() {
  case "$1" in
    hc|herdr|tmux|shell) ;;
    *) die "unsupported backend '$1' (expected hc, herdr, tmux, or shell)" ;;
  esac
  if [ "$1" != "shell" ] && ! command -v "$1" >/dev/null 2>&1; then
    die "backend '$1' selected but '$1' CLI is not installed"
  fi
}

cmd_detect() {
  local chosen="${DELEGATE_BACKEND:-}"
  if [ -z "$chosen" ]; then
    chosen=$(read_config_backend)
  fi
  if [ -n "$chosen" ] && [ "$chosen" != "auto" ]; then
    validate_backend "$chosen"
    echo "$chosen"
    return 0
  fi

  if { [ -n "${HC_TERMINAL_ID:-}" ] || [ -n "${HC_TERMINAL_SOCKET:-}" ]; } && command -v hc >/dev/null 2>&1; then
    chosen="hc"
  elif [ "${HERDR_ENV:-}" = "1" ] && command -v herdr >/dev/null 2>&1; then
    chosen="herdr"
  elif command -v tmux >/dev/null 2>&1; then
    chosen="tmux"
  else
    chosen="shell"
  fi

  validate_backend "$chosen"
  echo "$chosen"
}

json_str() {
  json_get "$1"
}

json_num() {
  local val
  val=$(json_get "$1" num)
  case "$val" in
    ''|*[!0-9]*) return 0 ;;
    *) echo "$val" ;;
  esac
}

herdr_self_id() {
  local out pane_id
  out=$(herdr pane current --current 2>/dev/null) || die "herdr pane current failed"
  pane_id=$(printf '%s' "$out" | json_str "result.pane.pane_id")
  [ -n "$pane_id" ] || die "could not parse pane_id from herdr pane current"
  echo "$pane_id"
}

herdr_start() {
  local name=${1:?worker name} cwd=${2:?worktree path} kind=${3:?worker kind}
  validate_name "$name"
  shift 3
  if [ "${1:-}" = "--" ]; then shift; fi
  local split_out pane_id
  split_out=$(herdr pane split --current --direction right --cwd "$cwd" --no-focus) \
    || die "herdr pane split failed"
  pane_id=$(printf '%s' "$split_out" | json_str "result.pane.pane_id")
  [ -n "$pane_id" ] || die "could not parse pane_id from herdr pane split"
  local out
  if ! out=$(herdr agent start "$name" --kind "$kind" --pane "$pane_id" ${1+-- "$@"} 2>&1); then
    case "$out" in
      *'"agent_not_ready"'*)
        # A startup dialog (e.g. folder trust) is waiting for the user: keep the pane.
        echo "$pane_id"
        echo "backend warning: worker '$name' is waiting at a startup dialog in pane $pane_id; ask the user to answer it" >&2
        exit 2 ;;
    esac
    herdr pane close "$pane_id" >/dev/null 2>&1 || true
    die "herdr agent start failed: $out"
  fi
  echo "$pane_id"
}

herdr_prompt() {
  local name=${1:?worker name} text=${2:?prompt text} wait_flag=${3:-}
  if [ "$wait_flag" = "--wait" ]; then
    herdr agent prompt "$name" "$text" --wait --until working --until blocked --timeout 60000
  else
    herdr agent prompt "$name" "$text"
  fi
}

herdr_status() {
  local name=${1:?worker name} out status seq
  out=$(herdr agent get "$name" 2>/dev/null) || return 1
  status=$(printf '%s' "$out" | json_str "result.agent.agent_status")
  seq=$(printf '%s' "$out" | json_num "result.agent.state_change_seq")
  [ -n "$status" ] || return 1
  echo "$status ${seq:-1}"
}

herdr_read() {
  local name=${1:?worker name}
  herdr agent read "$name" --source visible
}

herdr_keys() {
  local target=${1:?pane or worker}
  shift
  herdr pane send-keys "$target" "$@"
}

herdr_close() {
  local name=${1:?worker name} out pane_id
  out=$(herdr agent get "$name" 2>/dev/null || true)
  pane_id=$(printf '%s' "$out" | json_str "result.agent.pane_id")
  [ -n "$pane_id" ] || pane_id="$name"
  herdr pane close "$pane_id"
}

hc_self_id() {
  [ -n "${HC_TERMINAL_ID:-}" ] || die "HC_TERMINAL_ID is not set"
  echo "$HC_TERMINAL_ID"
}

hc_start() {
  local name=${1:?worker name} cwd=${2:?worktree path} kind=${3:?worker kind}
  validate_name "$name"
  shift 3
  if [ "${1:-}" = "--" ]; then shift; fi
  if hc_status "$name" >/dev/null 2>&1; then
    die "hc worker '$name' already exists"
  fi
  if [ "$#" -gt 0 ]; then
    hc run --bg --name "$name" --cwd "$cwd" "$kind" "$@" >/dev/null \
      || die "hc run failed"
  else
    hc run --bg --name "$name" --cwd "$cwd" "$kind" >/dev/null \
      || die "hc run failed"
  fi
  echo "$name"
}

hc_prompt() {
  local name=${1:?worker name} text=${2:?prompt text}
  hc send "$name" "$text"
}

hc_status() {
  local name=${1:?worker name} out top_state st seq
  out=$(hc get "$name" --json 2>/dev/null) || return 1
  top_state=$(printf '%s' "$out" | json_get "state")
  if [ "$top_state" = "finished" ]; then
    return 1
  fi
  st=$(printf '%s' "$out" | json_get "status.state")
  [ -n "$st" ] || st="idle"
  seq=$(printf '%s' "$out" | json_num "status.status_ms")
  [ -n "$seq" ] || seq=$(printf '%s' "$out" | json_num "status_ms")
  [ -n "$seq" ] || seq=$(printf '%s' "$out" | json_num "turn")
  echo "$st ${seq:-1}"
}

hc_read() {
  local name=${1:?worker name}
  hc read --lines 0 "$name"
}

hc_keys() {
  local name=${1:?worker name}
  shift
  hc keys "$name" "$@"
}

hc_close() {
  local name=${1:?worker name}
  hc kill "$name" >/dev/null 2>&1 || true
  hc rm "$name"
}

tmux_session() {
  if [ -n "${TMUX:-}" ]; then
    tmux display-message -p '#S' 2>/dev/null || echo "${DELEGATE_TMUX_SESSION:-mandor-agent}"
  else
    echo "${DELEGATE_TMUX_SESSION:-mandor-agent}"
  fi
}

tmux_target() {
  echo "$(tmux_session):$1"
}

tmux_self_id() {
  if [ -n "${TMUX_PANE:-}" ]; then
    echo "$TMUX_PANE"
  elif [ -n "${TMUX:-}" ]; then
    tmux display-message -p '#{pane_id}'
  else
    die "coordinator is not inside tmux, so workers cannot push to it"
  fi
}

# Keys typed while a TUI is still booting can be discarded, so wait until the
# screen shows something and then stays the same for 3 polls (bounded).
tmux_wait_ready() {
  local target=$1 max=${DELEGATE_TMUX_READY_S:-30} waited=0 same=0 screen prev=''
  while [ "$waited" -lt "$max" ]; do
    sleep 1
    waited=$((waited + 1))
    screen=$(tmux capture-pane -p -t "$target" 2>/dev/null) || screen=''
    case "$screen" in
      *[![:space:]]*) ;;
      *) same=0; prev=''; continue ;;
    esac
    if [ "$screen" = "$prev" ]; then same=$((same + 1)); else same=0; fi
    [ "$same" -ge 3 ] && return 0
    prev=$screen
  done
  echo "backend warning: worker screen not settled after ${max}s; read it before prompting" >&2
}

tmux_start() {
  local name=${1:?worker name} cwd=${2:?worktree path} kind=${3:?worker kind}
  validate_name "$name"
  shift 3
  if [ "${1:-}" = "--" ]; then shift; fi
  local sess
  sess=$(tmux_session)
  if ! tmux has-session -t "$sess" 2>/dev/null; then
    tmux new-session -d -s "$sess" -c "$cwd" || die "tmux new-session failed"
  fi
  if [ "$#" -gt 0 ]; then
    tmux new-window -d -t "$sess" -n "$name" -c "$cwd" "$kind" "$@" >/dev/null \
      || die "tmux new-window failed"
  else
    tmux new-window -d -t "$sess" -n "$name" -c "$cwd" "$kind" >/dev/null \
      || die "tmux new-window failed"
  fi
  tmux set-window-option -t "$sess:$name" remain-on-exit on >/dev/null 2>&1 || true
  tmux_wait_ready "$sess:$name"
  echo "$name"
}

tmux_prompt() {
  local name=${1:?worker name} text=${2:?prompt text} target
  if [[ "$name" =~ ^%[0-9]+$ ]]; then
    target=$name # coordinator pane id from self-id
  else
    validate_name "$name"
    target=$(tmux_target "$name")
  fi
  tmux send-keys -t "$target" -l -- "$text" || die "tmux send-keys failed"
  tmux send-keys -t "$target" Enter || die "tmux send-keys Enter failed"
}

validate_name() {
  local name=${1:-}
  case "$name" in
    ''|.|..|-*|*[!A-Za-z0-9._-]*) die "invalid worker name '$name'" ;;
  esac
}

tmux_status() {
  local name=${1:?worker name} dead target hash_file hash prev=''
  validate_name "$name"
  target=$(tmux_target "$name")
  dead=$(tmux list-panes -t "$target" -F '#{pane_dead}' 2>/dev/null | head -n 1) || return 1
  [ -n "$dead" ] && [ "$dead" != "1" ] || return 1
  mkdir -p "$STATE_DIR"
  hash_file="$STATE_DIR/${name}.hash"
  hash=$(tmux capture-pane -p -t "$target" 2>/dev/null | cksum | awk '{print $1":"$2}') || hash=''
  if [ -f "$hash_file" ]; then
    prev=$(cat "$hash_file" 2>/dev/null || true)
  fi
  if [ -n "$hash" ] && [ "$hash" != "$prev" ]; then
    printf '%s\n' "$hash" > "$hash_file"
    echo "working 1"
  else
    echo "idle 1"
  fi
}

tmux_read() {
  local name=${1:?worker name}
  validate_name "$name"
  tmux capture-pane -p -t "$(tmux_target "$name")"
}

tmux_keys() {
  local name=${1:?worker name}
  validate_name "$name"
  shift
  tmux send-keys -t "$(tmux_target "$name")" "$@"
}

tmux_close() {
  local name=${1:?worker name}
  validate_name "$name"
  rm -f "$STATE_DIR/${name}.hash"
  tmux kill-window -t "$(tmux_target "$name")"
}

shell_wt() {
  local name=${1:?worker name}
  validate_name "$name"
  local f="$STATE_DIR/${name}.wt"
  [ -f "$f" ] || return 1
  cat "$f"
}

shell_self_id() {
  die "push is not supported in headless shell backend"
}

kill_worker_pid() {
  local pid=${1:-} is_pgroup=${2:-0}
  [ -n "$pid" ] || return 0
  if [ "$is_pgroup" = "1" ] && [ "$pid" != "$$" ]; then
    kill -- "-$pid" >/dev/null 2>&1 || kill "$pid" >/dev/null 2>&1 || true
  else
    kill "$pid" >/dev/null 2>&1 || true
  fi
}

shell_start() {
  local name=${1:?worker name} cwd=${2:?worktree path} kind=${3:?worker kind}
  validate_name "$name"
  shift 3
  if [ "${1:-}" = "--" ]; then shift; fi
  local arg
  for arg in "$@"; do
    case "$arg" in
      acceptEdits|accept-edits|manual|plan|*=acceptEdits|*=accept-edits|*=manual|*=plan)
        die "headless shell backend requires auto/non-interactive mode; '$arg' is not supported" ;;
    esac
  done
  mkdir -p "$STATE_DIR" "$cwd/.delegate"
  printf '%s\n' "$cwd" > "$STATE_DIR/${name}.wt"
  printf '%s\n' "$kind" > "$cwd/.delegate/worker.cmd"
  for arg in "$@"; do
    printf '%s\n' "$arg" >> "$cwd/.delegate/worker.cmd"
  done
  echo "$name"
}

shell_prompt() {
  local name=${1:?worker name} text=${2:?prompt text} wt kind old_pid
  wt=$(shell_wt "$name") || die "unknown shell worker '$name'"
  [ -f "$wt/.delegate/worker.cmd" ] || die "missing worker.cmd for '$name'"
  if [ -f "$wt/.delegate/worker.pid" ]; then
    old_pid=$(cat "$wt/.delegate/worker.pid" 2>/dev/null || true)
    local is_pgroup=0
    [ -f "$wt/.delegate/worker.pgroup" ] && is_pgroup=1
    kill_worker_pid "$old_pid" "$is_pgroup"
  fi
  local -a lines=() args=()
  local line
  while IFS= read -r line || [ -n "$line" ]; do
    lines+=("$line")
  done < "$wt/.delegate/worker.cmd"
  kind="${lines[0]}"
  command -v "$kind" >/dev/null 2>&1 || die "worker CLI '$kind' is not installed"
  if [ "${#lines[@]}" -gt 1 ]; then
    args=("${lines[@]:1}")
  fi
  local -a launcher=()
  if command -v setsid >/dev/null 2>&1; then
    launcher=(setsid)
  elif command -v perl >/dev/null 2>&1; then
    launcher=(perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' --)
  elif command -v python3 >/dev/null 2>&1; then
    launcher=(python3 -c 'import os,sys; os.setsid(); os.execvp(sys.argv[1], sys.argv[1:])' --)
  fi
  if [ "${#launcher[@]}" -gt 0 ]; then
    echo "1" > "$wt/.delegate/worker.pgroup"
  else
    rm -f "$wt/.delegate/worker.pgroup"
  fi
  if [ "$kind" = "opencode" ]; then
    (
      cd "$wt" || exit 1
      nohup ${launcher[@]+"${launcher[@]}"} "$kind" run "$text" ${args[@]+"${args[@]}"} >> "$wt/.delegate/worker.log" 2>&1 </dev/null &
      echo $! > "$wt/.delegate/worker.pid"
    )
  else
    (
      cd "$wt" || exit 1
      nohup ${launcher[@]+"${launcher[@]}"} "$kind" -p "$text" ${args[@]+"${args[@]}"} >> "$wt/.delegate/worker.log" 2>&1 </dev/null &
      echo $! > "$wt/.delegate/worker.pid"
    )
  fi
}

shell_status() {
  local name=${1:?worker name} wt pid
  wt=$(shell_wt "$name") || return 1
  [ -f "$wt/.delegate/worker.pid" ] || return 1
  pid=$(cat "$wt/.delegate/worker.pid" 2>/dev/null || true)
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || return 1
  echo "working 1"
}

shell_read() {
  local name=${1:?worker name} wt
  wt=$(shell_wt "$name") || die "unknown shell worker '$name'"
  [ -f "$wt/.delegate/worker.log" ] || return 0
  tail -n 100 "$wt/.delegate/worker.log"
}

shell_keys() {
  die "keys is not supported in headless shell backend"
}

shell_close() {
  local name=${1:?worker name} wt pid
  validate_name "$name"
  wt=$(shell_wt "$name" 2>/dev/null || true)
  if [ -n "$wt" ] && [ -f "$wt/.delegate/worker.pid" ]; then
    pid=$(cat "$wt/.delegate/worker.pid" 2>/dev/null || true)
    local is_pgroup=0
    [ -f "$wt/.delegate/worker.pgroup" ] && is_pgroup=1
    kill_worker_pid "$pid" "$is_pgroup"
  fi
  rm -f "$STATE_DIR/${name}.wt"
}

main() {
  local cmd=${1:-}
  [ -n "$cmd" ] || die "usage: backend.sh <detect|self-id|start|prompt|status|read|keys|close> ..."
  shift

  if [ "$cmd" = "detect" ]; then
    cmd_detect
    return 0
  fi

  local backend
  backend=$(cmd_detect)
  case "${backend}:${cmd}" in
    herdr:self-id) herdr_self_id "$@" ;;
    herdr:start)   herdr_start "$@" ;;
    herdr:prompt)  herdr_prompt "$@" ;;
    herdr:status)  herdr_status "$@" ;;
    herdr:read)    herdr_read "$@" ;;
    herdr:keys)    herdr_keys "$@" ;;
    herdr:close)   herdr_close "$@" ;;
    hc:self-id)    hc_self_id "$@" ;;
    hc:start)      hc_start "$@" ;;
    hc:prompt)     hc_prompt "$@" ;;
    hc:status)     hc_status "$@" ;;
    hc:read)       hc_read "$@" ;;
    hc:keys)       hc_keys "$@" ;;
    hc:close)      hc_close "$@" ;;
    tmux:self-id)  tmux_self_id "$@" ;;
    tmux:start)    tmux_start "$@" ;;
    tmux:prompt)   tmux_prompt "$@" ;;
    tmux:status)   tmux_status "$@" ;;
    tmux:read)     tmux_read "$@" ;;
    tmux:keys)     tmux_keys "$@" ;;
    tmux:close)    tmux_close "$@" ;;
    shell:self-id) shell_self_id "$@" ;;
    shell:start)   shell_start "$@" ;;
    shell:prompt)  shell_prompt "$@" ;;
    shell:status)  shell_status "$@" ;;
    shell:read)    shell_read "$@" ;;
    shell:keys)    shell_keys "$@" ;;
    shell:close)   shell_close "$@" ;;
    *) die "command '$cmd' not implemented for backend '$backend'" ;;
  esac
}

main "$@"
