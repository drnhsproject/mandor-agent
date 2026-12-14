#!/usr/bin/env bash
# Wait for a worker without coordinator tokens, then print one word:
# REPORT, BLOCKED <seq>, STUCK, GONE or TIMEOUT.
# Usage: watch.sh <agent> <report> [stuck_s=600] [max_s=3600] [poll_s=10]
# SKIP_BLOCKED=<seq> ignores the block already reported; a later block has another seq.
agent=${1:?agent name} report=${2:?report path}
stuck=${3:-600} max=${4:-3600} poll=${5:-10}
skip_blocked=${SKIP_BLOCKED:-}
start=$(date +%s)
idle_since='' size='' misses=0

finish() { echo "$1"; exit 0; }

while :; do
  now=$(date +%s)
  if [ -s "$report" ]; then
    # Unchanged over one poll, so a half-written report is not read.
    new_size=$(wc -c <"$report")
    [ "$new_size" = "$size" ] && finish REPORT
    size=$new_size
    sleep "$poll"
    continue
  fi
  if out=$(herdr agent get "$agent" 2>/dev/null); then
    misses=0
    status=$(sed -n 's/.*"agent_status":"\([a-z]*\)".*/\1/p' <<<"$out")
    case $status in
      blocked)
        idle_since=''
        seq=$(sed -n 's/.*"state_change_seq":\([0-9]*\).*/\1/p' <<<"$out")
        [ -n "$seq" ] && [ "$seq" = "$skip_blocked" ] || finish "BLOCKED $seq" ;;
      idle|done)
        : "${idle_since:=$now}"
        [ $((now - idle_since)) -ge "$stuck" ] && finish STUCK ;;
      *) idle_since='' ;;
    esac
  else
    # One failed call can be a hiccup; three in a row means the agent is gone.
    misses=$((misses + 1))
    idle_since=''
    [ "$misses" -ge 3 ] && finish GONE
  fi
  [ $((now - start)) -ge "$max" ] && finish TIMEOUT
  sleep "$poll"
done
