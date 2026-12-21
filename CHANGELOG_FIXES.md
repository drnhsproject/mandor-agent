# Changelog of Fixes

### Fix #1 — Backend/watch reliability: bash 3.2 crash, JSON parsing, detection fallback, status tracking, and input guards

| Field | Value |
|---|---|
| Date | 2026-12-21 |
| Files | `skills/mandor-agent/scripts/backend.sh`, `skills/mandor-agent/scripts/watch.sh`, `README.md`, `tests/test_scripts.sh` |
| Problem | `shell_prompt` failed on macOS `/bin/bash` 3.2 (`mapfile` exit 127) and blocked command substitution `r=$(backend.sh prompt ...)` until worker exit; `cmd_detect` exited 1 when `HC_TERMINAL_ID`/`HERDR_ENV=1` was set without the CLI; greedy `sed` misparsed nested/duplicate JSON keys; `tmux_status`/`shell_status` always echoed `idle 1` causing false `STUCK`; `watch.sh` accepted `poll=0`/`00`; worker `$name` allowed `../` traversal in `$STATE_DIR`. |
| Root cause | `backend.sh` used bash 4+ `mapfile`, backgrounded a `cd && nohup` list holding parent stdout/stderr pipes, relied on greedy `sed` for JSON without CLI/type fallback, omitted `command -v` checks in `auto` mode, lacked `validate_name` on `$STATE_DIR` paths, and returned constant `idle 1` for `tmux`/`shell`. `watch.sh` lacked `set -u`, numeric `poll > 0` check, and trimmed `wc -c`. |
| Fix | Replaced `mapfile` with `while IFS= read -r` and moved `cd` outside backgrounded `nohup`; added `json_get` (`jq` -> `python3` -> `sed` with `num` mode and top-level key guard); gated `auto` detection with `command -v`; added `validate_name` across `tmux_status`/`tmux_close`/`shell_wt`/`shell_start`/`shell_close`; changed `shell_status` to `working 1` and added `cksum`-based activity detection to `tmux_status`; hardened `watch.sh` with `set -u`, `[ "$poll" -gt 0 ]`, and trimmed `wc -c`; synced `README.md` (`HERDR_ENV=1`); added `/bin/bash`-compatible `tests/test_scripts.sh`. |
| Verification | `MANDORAGENT-FIX-001` QA recheck `PASS` (`QA-1`..`QA-4` `FIXED-VERIFIED`); `/bin/bash tests/test_scripts.sh` passed `36 passed, 0 failed` (bash 3.2.57); `bash -n` and `/bin/bash -n` passed. |
| Lesson | Always test shell adapters under `/bin/bash` (3.2) and inside `$(...)` command substitution; `cd && nohup ... &` leaks parent pipes, and a `sed`-only JSON fallback must be tested directly so it does not silently regress numeric parsing or nested-key matching. |
| Log keywords | `mapfile`, `cmd_detect`, `json_get`, `shell_prompt`, `tmux_status`, `shell_status`, `validate_name`, `watch.sh`, `poll_s`, `MANDORAGENT-FIX-001` |
