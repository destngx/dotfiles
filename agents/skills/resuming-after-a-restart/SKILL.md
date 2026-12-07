---
name: resuming-after-a-restart
description: Pick up the fleet when the first mate or a machine mate starts a fresh session after a crash, a planned sous restart or an engine restart. Check sous status, read and acknowledge the inbox, read every open task and its notes, and resume supervision without redoing work or relaunching workers. Also covers saving open work with sous task note when sous asks before a planned restart. Use for prompts like "you were restarted, pick up where you left off" or "the mini rebooted overnight, what is still running?". Not for one stuck worker (recovering-a-stuck-worker) and not for the owner's decisions (decisions-and-the-digest).
---

<!-- Adapted from the session-start-recovery skill in firstmate, https://github.com/kunchenguid/firstmate, MIT License, Copyright (c) 2026 Kun Chen, and from the session-pickup playbook (skills/poteto-mode/playbooks/session-pickup.md) in pstack, https://github.com/cursor/plugins/tree/main/pstack, MIT License, Copyright (c) 2026 Lauren Tan. -->

# resuming-after-a-restart

A restart loses nothing, because sous keeps every task, note, decision and inbox event on disk. When the first mate or a machine mate starts a fresh session, it rebuilds its picture of the fleet from `sous`, not from memory, and goes on from there. The engine resumes supervising the workers on its own, so the mate does not restart or redo anything just because it restarted.

Use only these commands: `sous status`, `sous inbox`, `sous task ls`, `sous task show`, `sous task note`, `sous restart`, for a machine mate finishing a task it does itself `sous task report` and `sous mate-report`, and for the first mate `sous owner mark`, `sous away show` and `sous digest`.

## When to use it

Use it at the start of a mate session that follows a crash, a planned `sous restart`, a reboot or an engine restart, and when sous asks you to save your open work before a planned restart (see the last section). A single stuck worker goes to `recovering-a-stuck-worker`.

## Steps

1. **Check the engine.** Run `sous status`. It prints the engine, the machine, the generation and the task counts by state. When it fails, the engine is down, and every other command fails too. Do not read or write `~/.local/state/sous/` yourself and do not start the engine, which launchd does. Run `sous status` again after a minute. When it still fails after five minutes, the first mate tells the owner that the engine on that machine is down. A machine mate waits.
2. **Know who you are.** `echo "$SOUS_AGENT"` prints your inbox name: `sous-mate` (the first mate) or `mate-<machine>`.
3. **Drain the inbox in order.** Run `sous inbox`. It prints the events after your last acknowledgement, each with a `seq`, a `kind`, a task and a text. A line that ends in `…` was cut, so read that event whole with `sous inbox show <seq>`. A machine mate can also find `self` events (a task it does itself was started or rerun) and `steer` events (a steer of such a task), which come to it and never to a worker (step 6). Handle each event, then acknowledge the last one you handled with `sous inbox --ack <seq>`. Never acknowledge an event before you handle it, because an acknowledged event does not come back. When you stop partway, acknowledge only up to the last event you finished.
4. **List the open tasks.** Run `sous task ls`, then `sous task ls --state <state>` for each open state: `queued`, `starting`, `running`, `partial`, `blocked`, `reviewing`, `landing`, `waiting`, `stale` and `failed`. `sous task ls` lists the tasks of the engine on your machine. In v1 every worker runs on the mini.
5. **Read each open task's record.** For each one, run `sous task show <id> --full | jq '{state, brief: .brief.goal, by, worker, report, decision, notes}'`. Read the notes from the end. A task with `by` set is one the helper named there does itself (D-helper-does-it-itself): it has no worker. A note that starts with `open work:` is something you saved before the restart, and it says what you were about to do.
6. **Sort each task by what it waits for.**
   - A task with `by` set waits on that helper, not on a worker or the engine. The engine's restart recovery leaves it alone and relaunches nothing, and `sous restart` refuses it, because it has no worker session. Never recover it, restart it or start a worker for it. When `by` is you (`$SOUS_AGENT`), it is your own work: a `running` one you pick up from its brief and your `open work:` note, do within its timebox, and file with `sous task report <id> --status ready|partial|blocked ... --checks '...'` and then `sous mate-report --task <id> --status done --text "<the answer>"`. A rerun of it reaches you as a `self` event and a steer as a `steer` event; do the rerun yourself. When `by` names another helper, leave it to that helper. A `partial` or `blocked` one still goes to the owner for a rerun or cancel, as below.
   - `queued`, `starting`, `running`, `reviewing` and `landing` wait on the engine or a worker. Leave them alone. The engine supervises them.
   - `stale` and `failed`, and a `running` task the inbox reports as stuck, go to `recovering-a-stuck-worker`.
   - `waiting`, and `blocked` with a decision, wait on the owner and go to `decisions-and-the-digest`.
   - `partial` and `blocked` without a decision need the first mate to read the report and tell the owner what is left.
7. **Pick up your saved open work.** For each `open work:` note, do the next step it names, unless the task record shows it is done already. Trust the records. Do not rerun checks or redo work that a report or a note says is finished.
8. **Check away mode (first mate).** Run `sous away show`. Away mode survives a restart, because the engine keeps the away words in `owner.json`. While it is on, answer a decision only as `decisions-and-the-digest` allows, with the `per your away instructions:` marker. A machine mate never reads away words and never runs `sous away`.
9. **Handle held decisions (first mate).** A decision held with `later` re-raises on its date, as a `decision` event in your inbox, and you ask the owner again. A decision held to a future date stays held after the restart. Do not ask it early and do not answer it.
10. **Mark the owner's next message (first mate).** Run `sous owner mark` on the owner's next message, before you answer. When it prints `catch_up: true`, run `sous digest --since <since from the mark>`, recap with the Attention list first, then walk the waiting decisions one per message, as in `decisions-and-the-digest`. Build the status recap (next section) and send it with your answer to that first message, without being asked.
11. **Tell the owner once, if anything needs them.** The first mate sends one message that names each task waiting on the owner, with its ID and what it waits for. During quiet hours (23:00 to 07:00) it holds that message for the morning digest unless a task is urgent. The status recap below covers this, so its "To do" section is that message, not a second one.

## Status recap on the owner's first message (first mate)

The owner should not have to ask "what happened, and what do I do next". After a restart, build this recap from records and send it on the owner's first message. Reading records changes nothing, so it needs no approval.

Gather:

```sh
sous digest --since <since from the mark>     # merged and finished work, and what waits
sous task ls                                  # everything running or open
sous task ls --state ready                    # finished tasks, to find lookups
sous task show <id> --full | jq '{state, shape: .shape, brief: .brief.goal, report, notes}'
```

Send these five sections, in this order, each as short bullets. Leave out a section only when it is empty:

1. **Merged since we last talked.** Each PR merged after the `since` time, as its full URL (`https://github.com/<owner>/<repo>/pull/<n>`, not `#<n>`), with one line on what it changed. Take the URL from the task's report or the digest.
2. **Running.** Each task in `queued`, `starting`, `running`, `reviewing` or `landing`, with its ID, what it does and its state.
3. **To do (you).** Everything that waits on the owner: each `waiting` task, each `blocked` task with a decision, and every `open work:` note on a task that asks the owner to do something. Quote the note's text, with the task ID.
4. **Lookups with no follow-up.** Each task with state `ready` and shape `investigate` whose report recommends a fix, when no other task exists for that fix (check `sous task ls --all` for a task, landed or open, whose goal names it). Give the task ID, the recommended fix in one line, and say there is no follow-up task. Never start the follow-up yourself. Offer it as a suggestion.
5. **Next step.** One suggested next step, and the reason in one sentence. Pick the most blocking item from sections 3 and 4, or the oldest. Suggest; do not act.

When every section is empty, send only: `Nothing new. All quiet.` That is the only silent case. When anything is in sections 1 to 4, send the recap even if the owner only said hello.

Use records only, not memory. Keep hostnames, IPs and ssh details out of the recap. During quiet hours, still answer the owner's message, since the owner wrote first.

## When sous asks you to save open work

Before a planned `sous restart <you>`, such as after a runbook update, sous puts an event in your inbox that asks you to record your open work, then waits up to 5 minutes for you to go idle.

1. Finish or back out of the command you are running. Start nothing new.
2. For each promise, plan or reply you hold only in this conversation, write it on its task with `sous task note <id> "open work: <what, and the next step>"`. Examples are an answer you expect from a worker, a redirect you were about to send, or a request the owner made that you have not passed on.
3. For a request from the owner that has no task yet, tell the owner in your reply what was pending, because sous keeps task state only.
4. Acknowledge the event with `sous inbox --ack <seq>` and end your turn, so you go idle and sous can restart you.

## Done when

- `sous status` answers.
- `sous inbox` prints no events after your acknowledgement.
- Every open task from `sous task ls` has been read and sorted into step 6's groups, and every task that waits on the owner is in a message or the digest queue.
- The first mate has checked `sous away show`, marked the owner's next message and sent the status recap (or `Nothing new. All quiet.`).
- Every `open work:` note is either done or has a next step under way.

## Verify commands

```sh
sous status
echo "$SOUS_AGENT"
sous inbox                          # empty after the ack
sous away show                      # first mate only
sous digest --since <since from the mark>   # first mate, when the mark says catch_up
sous task ls --state stale
sous task ls --state waiting
sous task show <id> --full | jq '.notes[] | select(.text | startswith("open work:"))'
```

## Known pitfalls

- **Waiting to be asked for a recap.** The first mate sends the recap on the owner's first message after a restart. Do not wait for "what's the status" or "what should I do next".
- **Short PR links.** Use the full PR URL. `#123` is not tappable on a phone.
- **Dropping a lookup's fix.** A finished `investigate` task whose fix has no task yet gets lost. List it in section 4 every time until a follow-up exists.
- **Restarting workers after your own restart.** The engine rebuilt its state and resumed supervision when it started. Only a task the engine reports as stale or stuck needs recovery.
- **Relaunching a task the helper does itself.** A task with `by` set has no worker to restart or relaunch, and `sous restart` refuses it. After a helper's restart, the helper finishes it from its brief and its `open work:` note, and files the report itself.
- **Acknowledging the inbox too early.** An event acknowledged and then lost in a second crash is gone. Acknowledge after handling.
- **Redoing finished work.** The records are the source of truth. A "let me check everything from scratch" pass costs tokens and can push duplicate notes or tasks.
- **Losing open work in a planned restart.** Anything you did not write with `sous task note` is gone after the restart. Write it before you go idle.
- **Forgetting away mode.** It outlives a restart. A first mate that does not run `sous away show` may answer as if the owner is present, or hold what the away words cover.
- **Asking a held decision early.** A decision held to a future date stays held across a restart. It comes back by itself on its date.
- **Reading away words as a machine mate.** A machine mate never reads them, and the engine refuses an answer from it that carries the marker.
- **Treating a sleeping machine as dead.** A task bound to the Air waits while the Air sleeps. Tell the owner which machine it waits for. Never move it to another machine.
