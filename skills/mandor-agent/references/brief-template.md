# Worker Brief Template and Skill Hints

Loaded from `SKILL.md` during **Dispatch** when writing `$wt/.delegate/brief.md`.

## Brief checklist (self-contained)

The worker knows nothing of this conversation. Include every item below:

- Task text plus its `Accept`, `Test`, and `Verify` lines, copied from the plan.
- Plan's absolute path, read-only (`.agents/` is usually git-ignored, so it is absent in the worktree).
- Exact files the worker may edit. Anything else: report it, do not edit it.
- Exclusive port range and data folder (e.g., `4100-4199` for `t1`, `4200-4299` for `t2`, data in absolute path `$wt/.delegate/data`). If the project cannot use these, report `BLOCKED`.
- Create and edit files with the file-edit tool, not shell redirection, so edit approval applies.
- Work only in this worktree. Install dependencies if needed (fresh worktrees have none).
- Run the Verify command. Commit only your files by explicit path, never `.delegate/`. No `git push`, no extra agents.
- **Data-destroying ban**: never run database reset/wipe/drop/truncate, `rm -rf` on data, `git reset --hard`, `git clean -fd`, force-push, or removing a container that holds data. If needed, do not run it; write `BLOCKED` and the command in the report.
- Always write `.delegate/report.md` when done or stuck: `READY` or `BLOCKED`, commit SHA, changed files, real Verify command + outcome, and anything found outside the task.
- Optional skill hint line (one at most; see below).

## Push rule (only when harness has NO background wake)

With a background wake, omit this rule (`watch.sh` handles waking). Without a background wake, add:

> After writing the report: if it says `BLOCKED`, run `bash <skill>/scripts/backend.sh prompt <coordinator-id> "delegate <slug>-t1 BLOCKED"`. If it says `READY`, run `bash <skill>/scripts/backend.sh prompt <coordinator-id> "delegate <slug>-t1 READY <sha>"`. Use no `--wait`, and do not retry a failed push.

## Skill hint

Match the task to at most one row:

| Kind of task | Skill |
|---|---|
| UI design or slicing a design | reka-rupa |
| Business documentation | sastrakara |

Line to include (with `<name>` filled in):

> If the skill `<name>` is installed in your harness, use it for this task; if it is not, carry on without it. All rules of this brief win over the skill: its files, ports and data folder, work only in this worktree, no push, no extra agents, the data-destroying ban and the report. Do not wait for an answer: if the skill needs a decision, decide from the brief or write BLOCKED.

- Never suggest `smart-implement` to a worker (it edits the plan, starts reviewers, and commits).
- A worker lacking the hinted skill is not a failure; do not mark it failed/blocked or retry for that.
- Add rows to the table to support more skills.
