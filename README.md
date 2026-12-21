# mandor-agent

A coordinator plans and reviews while `agy`, `claude`, `pi`, `omp`, or `opencode` workers in Herdr, `tmux`, or a plain shell do the work in isolated git worktrees.

## Requirements

- A coordinator session inside the Herdr UI (`hc`), legacy `herdr`, `tmux`, or a plain shell (`bash`/`sh`/`zsh`), a git project, and a written plan or spec.
- In a plain shell without Herdr/tmux: a separate `tmux` session is used automatically if `tmux` is installed. Otherwise the headless `shell` mode is used (requires `auto` mode, logs to `.delegate/worker.log`).
- The worker CLIs you use are installed and logged in.

## Installation

Quickest way (Skills CLI):

```bash
npx skills add drnhsproject/mandor-agent
```

Or install manually from a clone of this repository:

- Claude Code:

  ```bash
  ln -s "$(pwd)/skills/mandor-agent" ~/.claude/skills/mandor-agent
  ```

- Other harnesses: link `skills/mandor-agent` to `~/.agents/skills/mandor-agent` (omp, Codex) or `~/.pi/agent/skills/mandor-agent` (pi).

- `agy` refuses to read a skill linked from outside `~/.gemini` (`hardcoded system protection boundary`), so **copy** the folder, and copy it again whenever the skill changes:

  ```bash
  mkdir -p ~/.gemini/config/skills/mandor-agent
  cp -R skills/mandor-agent/. ~/.gemini/config/skills/mandor-agent/
  ```

## Model and backend configuration

```bash
mkdir -p ~/.config/mandor-agent
cp config.example.json ~/.config/mandor-agent/config.json
```

For each agent, fill in `light`, `normal`, and `risky`. Each list is in order of preference: if the first model is refused or hits its limit, the next one is used. Optionally set `"backend": "auto"` (or force `"hc"`, `"herdr"`, `"tmux"`, `"shell"`). Never store keys or tokens in this file. Without it, the skill asks.

These lists are used for **Other harness**, and each model is checked against that CLI's model list (for example `agy models`). The model IDs in `config.example.json` are only placeholders; replace them with real IDs from the CLI output.

## Supported backends

Automatic detection order when `"backend": "auto"`:

| Priority | Backend | Description |
|---|---|---|
| 1 | `hc` | Herdr UI (`HC_TERMINAL_SOCKET` / active session) |
| 2 | `herdr` | Legacy Herdr CLI (`HERDR_ENV=1`) |
| 3 | `tmux` | The active `tmux` session, or a new detached one if `tmux` is installed |
| 4 | `shell` | Headless mode without a pane (requires `auto` mode, logs to `.delegate/worker.log`) |

To override temporarily, set `DELEGATE_BACKEND=hc|herdr|tmux|shell`.

## Usage

1. Write a plan, for example with `/smart-plan <feature>`.
2. Run `/mandor-agent <plan-path>`, or ask `smart-implement` to delegate with `mandor-agent`.
3. Choose a model option once for the whole run; you can then change it per task:
   - **Keep** (the coordinator session's model), **Down**, **Up**, or **Other harness**.
   - The recommendation follows difficulty: mechanical tasks go Down, ordinary tasks Keep, risky tasks Up.
   - Choose a mode, **auto** (recommended) or **accept-edits**, then approve. A model or mode already named in your request is not asked again.
4. The coordinator stops. `scripts/watch.sh` waits in the background without using tokens. It wakes the coordinator only when a report exists, a worker has been blocked on permission for 30 seconds, a worker has been idle for 10 minutes without a report, a pane or process is gone, or 60 minutes have passed. Once awake, the coordinator verifies, integrates the result, and closes the panes or processes of finished tasks. Worktrees and branches remain.
   - **Skill hint**: briefs for UI or design slicing tasks suggest `reka-rupa`, and business documentation tasks suggest `sastrakara`, only if that skill is installed in the worker's harness. The brief's rules still win over the skill, and `smart-implement` is never suggested to a worker. To add other skills, add rows to the `## Skill hint` table in `references/brief-template.md`.
5. Commits happen only when you ask. Review with `/smart-qa <plan>`.
6. Clean up `delegate/*` worktrees and state safely with `scripts/cleanup.sh`:

   ```bash
   bash skills/mandor-agent/scripts/cleanup.sh --slug <slug>                # dry-run (default)
   bash skills/mandor-agent/scripts/cleanup.sh --slug <slug> --apply        # remove clean worktrees + state
   bash skills/mandor-agent/scripts/cleanup.sh --slug <slug> --apply --delete-branches  # also delete merged branches
   ```

   A worktree counts as clean even if it holds the files the skill itself wrote: `.delegate/` and an `opencode.json` that only selects the model. Both are deleted with the worktree.

The skill's detailed references live in `skills/mandor-agent/references/`:

- `models-and-backends.md`: model lists, local configuration, permission modes, and worker quirks.
- `brief-template.md`: brief checklist, push fallback rule, and the `Skill hint` table.
- `collect-recovery.md`: handling `BLOCKED`/`STUCK`/`PROMPT_FAILED`, retries, and cleanup.

## Limitations

- In interactive mode (`accept-edits`), a worker may stop to ask for permission; approve it in its pane. The coordinator wakes when Herdr marks the worker `blocked`, or after 10 minutes idle.
- The headless `shell` mode refuses `accept-edits` and requires `auto` mode, because there is no interactive pane to approve permissions.
- Workers push `BLOCKED` or `READY <sha>` to the coordinator pane only when the harness cannot wake itself. A worker stuck at a permission dialog cannot send it, and the push command itself may trigger a permission dialog. The `shell` backend, and `tmux` when the coordinator is outside it, do not support push.
- A push can mix with text you are typing in the coordinator pane, and its sender cannot be authenticated. While workers are running, name the action when you approve it (for example `"commit t1"`).
- By default, `opencode` does not ask before editing or running commands; `pi` has no permission prompts.
- `opencode` rejects `--model` (`Unrecognized flag: --model`). The skill starts it without arguments and selects the model through `opencode.json` in the worktree (an existing project file is not overwritten; you are asked). The first prompt may return `agent_prompt_stalled` even though the text arrived; it is not resent, just wait for the report.
- If starting a worker still fails after one retry, the coordinator shows the error and you choose: retry, another worker, or the coordinator itself. A worker is never replaced silently; a replacement uses the same worktree.
- `omp` has no `auto` mode; `--approval-mode write` is used, and you are told.
- `auto` mode lets a worker run commands without asking. The brief forbids data-destroying commands, but that is only an instruction. A git worktree is not a sandbox.
- Tokens are saved only while waiting. On every wake-up, the coordinator rereads its context.
- A worker's passing tests do not prove correctness; the coordinator still reads the diff.
- The coordinator session must stay open while waiting for workers.

## License and credits

Released under the [MIT](LICENSE) license.

Inspired by the orchestration concept in `herdr-orchestration` (GDG Jakarta workshop, `RaihanParl/gdg-jakarta-agent-orchestration`).
