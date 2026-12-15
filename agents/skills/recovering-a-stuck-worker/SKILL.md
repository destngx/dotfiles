---
name: recovering-a-stuck-worker
description: Recover a sous worker that is stale, looping, silent or asking what its brief already answers, as the first mate or a machine mate. Read the task state, answer or redirect with sous task note, restart the worker with sous restart only when it is wedged, and stop after the second failed relaunch. Use for inbox events about a stale task, or prompts like "t-20261103-4k7q2m has been stale for 20 minutes" or "the herdr-glance worker keeps asking which branch to use". Not for a mate or engine that restarted (resuming-after-a-restart) and not for a worker that reported blocked on a decision (decisions-and-the-digest).
---

<!-- Adapted from the stuck-crewmate-recovery skill in firstmate, https://github.com/kunchenguid/firstmate, MIT License, Copyright (c) 2026 Kun Chen. -->

# recovering-a-stuck-worker

The first mate or a machine mate brings a stuck worker back to work, or stops trying and tells the owner. It reads the task's state first, then climbs a ladder: answer, redirect, restart, give up. Each rung is one `sous` command. The mate never types into a worker's pane, never starts a second worker on the same task, and never removes a worktree.

Use only these commands: `sous task ls`, `sous task show`, `sous task note`, `sous inbox`, `sous restart`, `sous status`. A helper filing a task it does itself also uses `sous task report` and `sous mate-report`.

## When to use it

Use it when the inbox has an event about a stale task, when a worker ended its turn with no report, or when a worker is looping, silent, repeating the same obstacle or asking a question its brief already answers. A mate or engine that restarted goes to `resuming-after-a-restart`. A worker that reported `blocked` with a question for the owner goes to `decisions-and-the-digest`.

## Steps

1. **Read the current state.** Run:

   ```sh
   sous task show <id> --full | jq '{state, updated, by, worker, report, notes, decision}'
   sous inbox
   ```

   Read the inbox events for this task in order. The worker fields that matter are `busy`, `seen`, `started`, `nudged`, `timebox_rung`, `launches`, `blocks` and `failures`. When `by` is set, the helper (`mate-<machine>`) does the task itself and there is no worker: go to "A task the helper does itself" below instead of the ladder.
2. **Rule out the cases that are not stuck.** Stop here and do nothing when any of these hold:
   - The task has `by` set. It has no worker to recover, redirect or restart (see "A task the helper does itself").
   - The worker waits for a butler helper: a task whose `helps` names it is open (`sous task ls`). Sous started it for a write the guard floor blocked, and the worker carries on when it commits (D-auto-butler). Recover the helper by these steps if it is the one stuck.
   - The state is `ready`, `reviewing`, `landing`, `landed` or `cancelled`. The work is finished.
   - The state is `waiting`, or the task is `blocked` with a decision. It waits on the owner, which `decisions-and-the-digest` handles.
   - The worker is busy and the timebox has not run out. A long turn is allowed. An unknown busy state counts as busy, never as idle.
   - The worker's context is low. Claude compacts and goes on, so that is no reason to restart it.
3. **Start a butler helper for a floor block.** When the worker waits because the guard floor refused a write under a `.claude` folder or a git hooks folder (`.husky`, `.githooks`) that its owner-approved brief lets it write, start the helper for it by this written rule, with no question to the sous mate or the owner: `sous task butler <id> --path <each blocked path> --why "<the worker's words: what to write, and the file that holds it>"`, then answer the worker with the helper's ID. When sous refuses, it says why (a path outside the brief or those folders, a brief the owner did not approve, an irreversible action): pass the question up with `sous task escalate` as before (D-auto-butler).
4. **Answer from the brief.** When the worker is waiting on a question its brief answers, run `sous task note <id> "<the answer in one line, quoting the brief field>"`. For example, `sous task note t-20261103-4k7q2m "brief.branch is feat/task-list and brief.base is main. Use those."` Sous delivers the note to the worker's inbox and rings its doorbell.
5. **Redirect a confused or looping worker.** Send one corrective note that names the next action, such as `sous task note <id> "Stop retrying the flaky e2e test. It is outside your scope. Run the unit tests in brief.verify, then file your report."` Check again after one heartbeat (10 minutes) with `sous task show <id> --full | jq '.worker.seen, .notes[-3:]'`.
6. **Restart a wedged worker.** A worker is wedged when it is looping after a redirect, does not respond, hits the same obstacle again, or its pane has no agent. First record the progress so the new session starts from it, then restart it:

   ```sh
   sous task note <id> "progress before restart: <what is done, what is next>"
   sous restart task-<id>
   ```

   Sous asks the worker to save its open work, waits up to 5 minutes for it to go idle, then starts a new session in the same worktree with the same task ID, the brief, the notes and a new token. The branch, commits and uncommitted files stay. Check it with `sous task show <id> --full | jq '.state, .worker.launches, .worker.seen'`: the state is `running`, `launches` went up by one, and `seen` is recent.
7. **Stop after the second failed restart.** When the worker is still stuck after two restarts in this recovery, do not restart it again. Record the failure with `sous task note <id> "recovery failed after 2 restarts: <what happened>"`. The first mate then tells the owner in one message: what failed, what is kept (the branch, the commits and the worktree path from `.worker.worktree`), what it means for the goal, and the options, such as cancel, restart with a narrower brief, or leave it for the owner to look at. Follow `decisions-and-the-digest` for that message and for quiet hours. A machine mate leaves the note and the first mate picks it up.

### A stuck reviewer

A task in `reviewing` whose reviewer is idle and has filed no verdict is a stuck reviewer, not a stuck worker. Never restart the worker (`task-<id>`): its work is done, and `sous restart` refuses a task in review.

1. Read the reviewer's pane: `sous herdr pane read <review.pane> --source recent_unwrapped`. Note why it did not file: a refused `sous task review`, an error, or no sign of work.
2. Leave it when `review.blocks` is past the block budget: the engine relaunches the reviewer once by itself, and parks a decision the second time (D-reviewer-recovery).
3. Otherwise relaunch it: `sous restart review-<id>`. It closes the reviewer and starts a fresh one on the same head; the worker and its report stay.
4. A parked review is the owner's: the standing permission settles only a rerun, and a rerun relaunches the worker whose work is done. Never settle it with `rerun --standing`. Back a fresh review with `sous task recommend <id> review --why "<the reviewer's last lines>"`, or another option when the pane shows the review itself cannot run.
5. Stop after the second failed relaunch and tell the sous mate with the reviewer's last lines.

### A task the helper does itself

A machine mate (the helper) may do a read-only lookup itself with `sous task add --handoff SEQ --self` (D-helper-does-it-itself). The engine marks such a task with `by` (the helper's name, in `sous task show <id>`), starts no worker for it, and sends the helper a `self` event. It has no worker session, so there is no pane to watch, no stale check and no relaunch, and `sous restart` refuses it. Never answer it with the ladder above and never start a worker for it.

- **When `by` is you** (it matches `echo "$SOUS_AGENT"`), the task is your own work, not a stuck worker. Do the lookup as its brief says, within its timebox, then file it as a worker would: `sous task report <id> --status ready|partial|blocked --summary "..." --evidence "..." --checks '...'`, followed by `sous mate-report --task <id> --status done --text "<the answer>"`. At the timebox, report `partial` with what you have and what is left.
- **When `by` names another helper**, that helper is doing it, and only it can move the task. The first mate sends a steer with `sous task note <id> "<the next action in one line>"`, which reaches that helper as a `steer` event, never a worker. When the helper is not alive in `sous status`, follow "A stuck machine mate" below for the helper, not for the task.
- **A `partial` or `blocked` report** gets the owner's rerun or cancel, as a worker's does. A rerun goes back to the helper as a `self` event, never to a worker.

### A stuck machine mate

The first mate restarts a machine mate with `sous restart mate-<machine>` only when `sous status` shows the mate is not alive. The engine allows 3 relaunches of a mate per hour. After that it raises one alarm and stops relaunching until the owner acts. Do not try again past the alarm. Tell the owner instead.

## Done when

One of these holds, and `sous task show <id>` shows it:

- The worker is moving again: `.worker.seen` changed after your note or restart, or a new note or report arrived.
- The worker filed a report, and `.state` is `ready`, `partial` or `blocked`.
- After two failed restarts, the last note records the failure, and the owner has the message from step 6.

## Verify commands

```sh
sous status
sous task show <id> --full | jq '{state, by, worker: {busy: .worker.busy, seen: .worker.seen, launches: .worker.launches, blocks: .worker.blocks}}'
sous task show <id> --full | jq '.notes[-5:]'
sous inbox
```

## Known pitfalls

- **Recovering a task the helper does itself.** A task with `by` set has no worker. `sous restart` refuses it, a second worker would split the work, and a long pause is the helper reading. Steer the helper with a note, or let the owner rerun it.
- **Restarting a finished worker.** A worker whose PR is open and whose report is filed is done, even when its pane is idle. Restarting it wastes a launch and can push a commit over reviewed work.
- **Believing the liveness line alone.** "Stale" means no state change for 240 seconds. Read the notes and the report before you act. The worker may be in one long test run.
- **Starting a butler task by hand.** A worker blocked on a `.claude` or git hooks write its approved brief covers needs `sous task butler`, not a `sous task add --profile butler` or a question to the owner. The engine refuses `butler` from you on `sous task add`, and a separate task lands apart from the work that needs it.
- **A second worker on the same task.** A butler helper from `sous task butler` is not one: it shares the worktree on purpose, writes only the blocked paths and closes at its report. Never create another worktree or task for the same work while the first worktree exists. Two copies split one task, and only one of them lands.
- **Tearing down unlanded work.** A worktree with commits or uncommitted changes stays until the owner decides, even after a failed recovery.
- **Restarting in a loop.** Each restart costs a launch, and a worker that fails twice will most likely fail a third time. Stop at two and tell the owner.
- **A long nudge.** Notes reach the worker as inbox events. One line that names the next action works. A paragraph of advice becomes a second brief.
