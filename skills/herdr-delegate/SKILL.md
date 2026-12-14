---
name: herdr-delegate
description: Delegates the tasks of a saved plan or spec to coding-agent workers (agy, claude, pi, omp, opencode) in Herdr panes and isolated git worktrees, suggests a model per task, then ends the turn so the coordinator spends no tokens while workers run, and reviews the result when woken. Use when the user says /herdr-delegate, or asks to delegate, hand off, or parallelise plan tasks to Herdr workers, alone or together with smart-implement. Not for plain pane control (use herdr), and not for work with no written plan or spec.
---

# herdr-delegate

You are the coordinator: you delegate, wait without spending tokens, verify and review.
Workers write the code. Flow: **Check -> Propose -> Approve -> Dispatch -> Stop -> Collect -> Integrate -> QA.**

Reply in the user's language.

## Check

1. `test "${HERDR_ENV:-}" = 1`. If it fails, stop: this session is not inside Herdr. Never set the variable yourself.
2. A written plan or spec must exist (for example `.agents/plans/...`). None: stop and suggest `/smart-plan`.
3. `git status --porcelain`. Worktrees start from HEAD, so uncommitted changes that a task depends on
   are invisible to workers. Tell the user and ask before continuing.
4. The installed CLI is the authority for syntax: `herdr agent`, `herdr pane`.

## Propose

Check what is installed (`command -v claude agy pi omp opencode`) and list models now; never suggest an
id that is not in the output: `agy models` · `pi --list-models` · `omp models` · `opencode models` ·
claude takes the aliases `haiku`, `sonnet`, `opus`.

**The user chooses first.** Show the tasks (files, parallel or after which task) and the available
agents, and ask who does each one. An agent or model the user already named is final. A task may also be
done by the coordinator itself. Suggest only for the tasks the user leaves open.

**Model choices come from the user's local file** `~/.config/herdr-delegate/config.json` (format:
`config.example.json` in this skill's repository):

    { "maxWorkers": 2, "agents": { "<agent>": { "light": [...], "normal": [...], "risky": [...] } } }

Difficulty: `light` = mechanical, 1 file; `normal` = a feature; `risky` = cross-file, auth, data or money.
Each list is in order of preference. Use the first entry that the agent's model list shows. When the
provider refuses it or its limit is used up, take the next entry and tell the user. No entry left, or no
entry for that difficulty: show the listed models and ask.

No config file: ask which agents and models to use, then offer to save the answer to that path. Write it
only when the user says yes. Never put keys or tokens in it. An explicit choice in the current request
overrides the file for this run.

- A listed model can still be refused by its provider. Show the error.

Show one table: task, files, agent, model, chosen by (user or suggestion), order. Run tasks in parallel
only when their files do not overlap and neither depends on the other. At most `maxWorkers` at once (2 when not set).

## Approve

Wait for the user's go. They may change any agent or model. Ask at the same time how workers handle
permission prompts:

- **Edits only (default):** `claude -- --permission-mode acceptEdits`, `agy -- --mode accept-edits`,
  `omp -- --approval-mode write`. A worker may stop as `blocked` on a command; the user answers it in that pane.
- **opencode** does not ask before edits or commands unless its own config says so. Say this when
  proposing it, and use it only if the user accepts.
- **Skip all prompts:** only when the user chooses it in this run. Read the CLI's `--help` for the flag.
  Say that a git worktree is not a sandbox.

The go authorizes local worktrees, `delegate/*` branches and worker commits on those branches.
Nothing else: no push, merge, deploy, or commit on the user's branch.

## Dispatch

Per task (`T1` here; `slug` is a short name for the plan):

```bash
base=$(git rev-parse HEAD)
wt="$(git rev-parse --show-toplevel)/../$(basename "$(git rev-parse --show-toplevel)")-<slug>-t1"
git worktree add "$wt" -b delegate/<slug>-t1 "$base"
mkdir -p "$wt/.delegate"
herdr pane split --current --direction right --cwd "$wt" --no-focus   # id: .result.pane.pane_id
herdr agent start <slug>-t1 --kind <agy|claude|pi|omp|opencode> --pane <pane-id> -- --model <model> <permission args>
```

A path or branch that already exists: stop and report it; never reuse or delete it.
A fresh worktree has no installed dependencies; put the install command in the brief.

A claude worker in a new folder stops at a trust dialog (`agent_not_ready`): ask the user to answer it in
that pane, run `herdr agent wait <name> --until idle --until done` in the background, then send the brief.

A new pane may still be running shell startup (an update prompt can swallow typed characters). If
`agent start` times out, read the pane, clear the line with `herdr pane send-keys <pane> ctrl+c`, retry once.

Write `$wt/.delegate/brief.md`, self-contained (the worker knows nothing of this conversation):

- The task text and its Accept, Test and Verify lines, copied from the plan.
- The plan's absolute path, read-only (`.agents/` is usually git-ignored, so it is not in the worktree).
- Files it may edit. Anything else: report it, do not edit it.
- Create and edit files with the file-edit tool, not shell redirection, so edit approval applies.
- Work only in this worktree. Run the Verify command. Commit only your files by explicit path, never `.delegate/`.
  No push, no extra agents.
- Last step, always: write `.delegate/report.md`: `READY` or `BLOCKED`, commit SHA, changed files,
  the Verify command with its real outcome, anything found outside the task.

Then run this as a **background** command, one per worker (in Claude Code: `run_in_background: true`):

```bash
herdr agent prompt <slug>-t1 "Read .delegate/brief.md and do it." --wait --timeout 3600000
```

Record task, agent, model, pane, worktree, branch and `base` in the project's `handoffs/<slug>-delegate.md`
(create it), so a later session can resume.

## Stop

Say which workers are running and **end the turn**. The background command wakes you when a worker
settles. Do not read panes, poll, sleep or "check in" meanwhile.

If your harness cannot run a background command that wakes it, send the prompt without `--wait`,
end the turn, and tell the user to say "continue" when the workers are done. Then go to Collect.

## Collect

On wake, read only `.delegate/report.md`.

A wait can return while the worker is still busy or blocked. No report: check `herdr agent get <name>`;
`working` means wait again, `blocked` means tell the user, then wait with `--until idle --until done`.

- **READY:** check `git -C "$wt" status --porcelain`, `git -C "$wt" diff --stat <base>..<sha>` (only allowed files),
  then run the task's Verify yourself in the worktree. A report is a claim, not proof.
  Also read the diff and probe each Accept criterion: the worker's own tests can pass over real defects.
- **No report:** `herdr agent read <name> --source recent-unwrapped --lines 40`. An idle agent is not a finished one.
- **Agent blocked:** show the user the question and the pane. Never answer an approval dialog for them.
- **Timeout or stalled:** do not resend the prompt. Check `herdr agent get <name>`, then run
  `herdr agent wait <name> --timeout 3600000` in the background.
- **Fix needed:** prompt the same worker with the specific defect, again in the background.
  After 2 failed rounds, stop and ask the user.

A task that depends on this one is dispatched only after integration. Its base must contain that work,
which needs a commit: ask the user before committing.

## Integrate

Bring verified work into the user's checkout without committing:

```bash
git diff --binary <base> <sha> | git apply
```

A rejected patch: stop and show it; do not force it. After all tasks, run the plan's full verification.
Keep worktrees and panes; list them and remove them only when the user asks.

## With smart-implement

Follow smart-implement for everything except writing the code: its checks, approval, scope trace,
review, plan ticks and log stay with you. This skill replaces only its Step 4. Tick a task after your
own Verify passed on the integrated result. Workers never edit the plan file.

## QA

Review happens here, in the coordinator session: run the project's checks, then offer `/smart-qa`.
Never ask the worker that wrote the code to approve it.
