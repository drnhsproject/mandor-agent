# Changelog of Fixes

### Fix #3 — Worktree cleanup script (`cleanup.sh`) slug-boundary fix and `SKILL.md` split into `references/`

| Field | Value |
|---|---|
| Date | 2026-12-21 |
| Files | `skills/mandor-agent/scripts/cleanup.sh`, `skills/mandor-agent/SKILL.md`, `skills/mandor-agent/references/models-and-backends.md`, `skills/mandor-agent/references/brief-template.md`, `skills/mandor-agent/references/collect-recovery.md`, `README.md`, `tests/test_scripts.sh`, `.github/workflows/test.yml` |
| Problem | Cleaning up `delegate/*` worktrees and `$STATE_DIR` files was manual; `SKILL.md` was `296` lines loaded on every trigger; during QA of the new `cleanup.sh`, `--slug plan1` prefix-matched `delegate/plan10-t1`. |
| Root cause | `cleanup.sh` matched branches with `case "$b" in "${prefix}"*)`, omitting an exact-or-delimiter (`-`) boundary check. |
| Fix | Added dry-run-by-default `cleanup.sh` (`--apply`, `--force`, `--delete-branches` using safe `git branch -d`, state cleanup, slug validation); fixed `--slug` matching to require exact `refs/heads/delegate/${SLUG}` or `refs/heads/delegate/${SLUG}-*`; split `SKILL.md` (`296` -> `103` lines) into 3 reference files while keeping core safety invariants inline; updated `README.md`, `tests/test_scripts.sh` (`run_cleanup`), and `.github/workflows/test.yml`. |
| Verification | `cleanup-and-skill-split` QA recheck `PASS` (`QA-1` `FIXED-VERIFIED`: matched `delegate/plan1` and `delegate/plan1-t1`, excluded `delegate/plan10-t1`); `bash -n` passed on all 4 scripts; full suite grew from `60 passed, 0 failed` to `67 passed, 0 failed` on both `/bin/bash` (macOS 3.2) and `bash`. |
| Lesson | Prefix-matching branch or resource slugs without a delimiter (`-` or `/`) silently hits sibling names like `plan10`; always test slug filters with a numeric-suffix neighbor in the regression suite. |
| Log keywords | `cleanup.sh`, `dry-run`, `delete-branches`, `slug`, `plan10`, `SKILL.md`, `references`, `QA-1`, `cleanup-and-skill-split` |

### Fix #2 — Review hardening & QA fixes: `validate_name` leading-dash guard, `shell_prompt` process-group cleanup, `json_get` scoped fallback, `watch.sh` arg validation, and CI

| Field | Value |
|---|---|
| Date | 2026-12-21 |
| Files | `skills/mandor-agent/scripts/backend.sh`, `skills/mandor-agent/scripts/watch.sh`, `skills/mandor-agent/SKILL.md`, `config.example.json`, `README.md`, `tests/test_scripts.sh`, `.github/workflows/test.yml` |
| Problem | `shell_start` accepted `=`-form interactive flags (`--permission-mode=acceptEdits`, `--mode=manual`) and failed silently when worker binaries were missing; `validate_name` was omitted on `herdr_start`/`hc_start`/`tmux_*` and allowed leading dashes (`-bad`); `hc_start` lacked duplicate checks; `tmux_start` omitted `remain-on-exit on`; `json_get` `sed` fallback was greedy for numeric/nested keys; `watch.sh` validated only `poll_s`; child processes spawned by `shell_prompt` survived `shell_close` on macOS without `setsid`; no CI workflow existed. |
| Root cause | Mode filtering matched exact tokens only; `validate_name` allowed `-*` and was not called across all backends; `sed` regexes lacked brace-depth scoping; macOS non-interactive subshells inherit the caller process group without `setsid`, and `perl` needed `--` before forwarding `-p` to the worker command; `tests/test_scripts.sh` hardcoded `/bin/bash`. |
| Fix | Added `validate_name` (now rejecting `-*`) to `herdr_start`/`hc_start`/`tmux_*`; added `hc_start` duplicate check and `tmux_start` `remain-on-exit on`; rejected `*=acceptEdits|*=accept-edits|*=manual|*=plan` in `shell_start`; checked `command -v "$kind"` before `nohup`; spawned shell workers in a new session via `setsid`/`perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' --`/`python3 ... --` with `.delegate/worker.pgroup` marker so `kill_worker_pid` terminates the worker process group without requiring `ps`; replaced `sed` JSON fallback with brace-depth-aware POSIX `awk` (`\037` delimiter); added `require_pos_int` in `watch.sh`; normalized `$BASH_BIN` and expanded `tests/test_scripts.sh`; added `.github/workflows/test.yml`; updated `SKILL.md`, `config.example.json`, and `README.md`. |
| Verification | `review-hardening-and-ci` QA recheck `PASS` (`QA-1` and `QA-2` `FIXED-VERIFIED`); `bash -n` and `/bin/bash -n` passed; mock-CLI suite grew from `36 passed, 0 failed` to `60 passed, 0 failed` on both `/bin/bash` (macOS 3.2) and `bash`; `shell_close` and re-prompt killed both worker and child PIDs (`3923,3929`, `3942,3944`). |
| Lesson | Reject leading `-*` in CLI-facing identifiers; pass `--` after `perl -e` / `python3 -c` when exec'ing commands that receive flags like `-p`; prefer a `worker.pgroup` marker written after `setsid` over calling `ps` inside restricted sandboxes; use octal `\037` in BSD/macOS `awk` instead of `\x1f`. |
| Log keywords | `validate_name`, `kill_worker_pid`, `worker.pgroup`, `setsid`, `json_get`, `remain-on-exit`, `require_pos_int`, `BASH_BIN`, `QA-1`, `QA-2`, `review-hardening-and-ci` |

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
