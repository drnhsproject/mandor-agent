# Models, Backends, and Worker Quirks

Loaded from `SKILL.md` during **Propose** and **Approve**.

## Model discovery

Check installed CLIs (`command -v claude agy pi omp opencode`) and list models; never suggest an id that is not in the output:
- `agy models`
- `pi --list-models`
- `omp models`
- `opencode models`
- `claude` takes aliases `haiku`, `sonnet`, `opus`.

## Local config (`~/.config/mandor-agent/config.json`)

Format (see `config.example.json` in the repo):

```json
{ "maxWorkers": 2, "agents": { "<agent>": { "light": [...], "normal": [...], "risky": [...] } } }
```

- Difficulty: `light` = mechanical, 1 file; `normal` = a feature; `risky` = cross-file, auth, data or money.
- Each list is in preference order: pick the first id the agent's model list shows. If refused or quota exhausted, take the next entry and tell the user.
- No config file: ask which agents/models to use and offer to save it (write only when the user says yes; never store keys or tokens).
- An explicit choice in the current request overrides the file for this run.

## Model options (asked once for the run)

- **Keep:** your current model on your own harness (pass full model id when the CLI accepts it).
- **Down / Up:** next weaker / stronger model in the same family (`claude`: `haiku` < `sonnet` < `opus` < `fable`; others: listed tier order, else config `light` < `normal` < `risky`, else ask).
- **Other harness:** each other installed worker CLI with the first matching config entry for the task's difficulty.
- Recommend by difficulty: `light` -> Down, `normal` -> Keep, `risky` -> Up (fallback: Keep, or ask if no Keep).
- If a listed model is refused by its provider, show the error and ask which option to use instead.

## Permission modes

| Worker | **auto (recommended)** | accept-edits |
|---|---|---|
| claude | `-- --permission-mode auto` | `-- --permission-mode acceptEdits` |
| agy | `-- --mode auto` | `-- --mode accept-edits` |
| omp | no auto mode: `-- --approval-mode write` | `-- --approval-mode write` |

- **omp** with auto chosen: tell the user before the go that it runs with `write` instead.
- **pi** and **opencode** have neither mode (`pi` has no approval prompts; `opencode` asks only per its own config; never pass `opencode --auto`). Warn before the go.
- **headless `shell` backend**: refuses `accept-edits`, `acceptEdits`, `manual`, and `plan` (both space and `=` forms) because there is no interactive PTY; use `auto` / non-interactive mode. Follow-up `fix.md` spawns a fresh process logged to `.delegate/worker.log`.
- **Skip all prompts** is not auto: never recommend it; use only if explicitly chosen in this run. Remind that a git worktree is not a sandbox.
- **claude** without auto for its model/account (e.g., Haiku 4.5) starts in Manual silently. After starting a claude worker in auto and before its brief, read its pane (`backend.sh read <name>`); if no auto mode is shown, tell the user and offer accept-edits.

## Worker-specific start quirks

- **opencode** rejects `--model` (`Unrecognized flag: --model`). Start it with no args and set `{"model": "<provider/model>"}` in `$wt/opencode.json` before starting. Never commit it. If `$wt/opencode.json` or `opencode.jsonc` already exists, do not overwrite it — ask the user. Its first prompt can return `agent_prompt_stalled` even when text arrived; do not resend, follow `PROMPT_FAILED` in `references/collect-recovery.md`.
- **claude** in a new folder can stop at a startup dialog such as folder trust (`agent_not_ready`). On `herdr`, `start` then exits 2, prints the pane id, and leaves the pane open: ask the user to answer it in that pane (do not start again), wait until `backend.sh status <name>` reports `idle` or `done` (or `watch.sh` wakes), then send the brief.
- If `backend.sh start` times out, retry once (the adapter closes a failed split pane). If retry fails too, show the error and visible output (`backend.sh read <name>`) and ask: retry, another worker, or coordinator itself. Never switch silently.
