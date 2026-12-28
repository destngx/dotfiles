---
name: feature
description: Build a new feature as a sous worker, from the brief to one commit and a filed report. Use when a sous brief (SOUS_TASK_ID is set) asks to add, build, support or extend behaviour, such as "add a CSV export button to the transactions page" or "implement the feature in your brief". Not for fixing a reported bug (bug-fix), for a task that only answers a question (writing-a-report), or for the owner's own sessions with no sous task.
---

<!-- Adapted from the feature playbook (skills/poteto-mode/playbooks/feature.md) and the verify-and-ship guide in pstack, https://github.com/cursor/plugins/tree/main/pstack, MIT License, Copyright (c) 2026 Lauren Tan. -->

# feature

A sous worker builds one feature for one task. The task starts from a brief that sous wrote, and it ends at ready: one commit on top of its base and a report with evidence. Your machine mate pushes the branch and opens the PR. The worker never merges. After a reviewer passes the work, the engine applies the merge rules and lands it or asks the owner.

## When to use it

Use this runbook when `SOUS_TASK_ID` is set and the brief asks for new or extended behaviour, such as a new screen, flag, endpoint or option. A brief that asks to fix wrong behaviour goes to `bug-fix`. A brief that asks a question and changes no file goes to `writing-a-report`.

## Steps

1. **Read the brief.** Run `sous task show "$SOUS_TASK_ID" --full` and read `.brief`. It holds the owner's words, the goal, the repo, the branch and base, the scope (`write` and `deny` paths), the context, the done condition, the verify commands, the timebox, the forbidden actions and the report shape. Compare the branch and base with the brief you were started with. If they differ, or a field you need is empty, do not guess: ask with `sous task ask "$SOUS_TASK_ID" "<what is missing or differs>"` and wait; report `blocked` only when the answer leaves you nothing to act on.
2. **Get the worktree with the `gwf` skill.** When `.worker.worktree` in `sous task show --full` names a worktree and your working directory is inside it, stay there. Otherwise run `cd "$(gwf create <branch> <base>)"` with the brief's branch and base. If `gwf` prints `skipped untrusted .gwf/setup` or `.gwf/setup failed`, ask with `sous task ask`, giving the command the owner runs from the worktree, `gwf trust`, and wait; report `blocked` only when the answer leaves you nothing to act on. Do not install dependencies another way.
3. **Read the repo's rules.** Read the repo's `AGENTS.md` and the files the goal touches. Find how the repo already solves the nearest problem, and follow that pattern. Note which of the repo's own commands test, type-check and lint the files and packages you will change and those that use them. You run those; the reviewer runs the brief's `verify` list in full.
4. **Decide the design before you write code.** Name the data shape, the files you will change and how you will prove the feature works. Keep every change inside the brief's `scope.write` paths and outside `scope.deny`. When the goal needs a path outside the scope, or a choice the brief does not settle, see "Decisions" below. When the change spans several apply or deploy units, check whether one needs another applied first, such as an IAM permission another stack's apply uses. If so, write the `Apply order`, dependencies first, for the PR description and the report (`opening-a-pr` step 8).
5. **Build in small units.** Make one change, run the narrowest check that covers it, then commit. Write conventional commits in the repo's style. Commits carry no agent name, no task ID and no `Co-Authored-By` line. Add tests for the new behaviour next to the existing tests for that code. Step 7 squashes these commits into one before the report.
6. **Record progress.** At each real decision or finished unit, run `sous task note "$SOUS_TASK_ID" "<one line>"`. A relaunched worker and the reviewer read these notes.
7. **Squash to one commit.** Every PR lands as exactly one new commit on its base. Unless the header of the brief has `Commits: N`: then keep exactly N and do not squash. After your last commit, including the commits that fix a reviewer's issues, check that `git status --short --ignore-submodules=none` prints nothing and run `git log --oneline "origin/<base>..HEAD"`. When it lists more than one commit, run `git reset --soft "$(git merge-base origin/<base> HEAD)"` and make one `git commit`. Its message is a conventional commit in the repo's style that names the whole change, with no agent name, no task ID and no `Co-Authored-By` line. When a later step changes a file, fold the change into that commit with `git commit --amend` instead of adding a second one. When the branch is already on the remote, whoever pushed it, the squash rewrites it like the rebase in step 8, so file the ready report with `--force-push --head <sha>`.
8. **Rebase onto the latest base.** Before every ready report, including one after a reviewer sends issues back, ask your machine mate for a fetch with `sous task ask "$SOUS_TASK_ID" "Please fetch origin in this task's repo" --short "Get the latest code from GitHub"`, wait for its answer in `sous inbox`, then run `git rebase --reapply-cherry-picks origin/<base>`, so the branch already holds the latest base when it goes to review and landing. `--reapply-cherry-picks` keeps a commit whose change to a submodule that `.gitmodules` hides is not on the base, which a plain rebase drops; a commit already on the base is replayed and dropped when it turns out empty, so it can conflict where a plain rebase skipped it. Your sandbox holds no git credential, so never run `git fetch` yourself: the machine mate runs `git fetch origin` in the task's repo with the owner's credentials and answers with its exit code. When the fetch fails, rebase onto the `origin/<base>` you have and say so in the report. Write down every file git reports as conflicted. Resolve each one so that both the base's change and yours survive, then `git add` it and `git rebase --continue`. Never use `-X ours`, `-X theirs` or `git checkout --ours/--theirs` to make a conflict go away. When the two changes cannot both hold, or the fix is a product choice, ask with `sous task ask` instead of picking a side. Then run step 9 on the rebased head: the tests of your change, not the full suites, and list the conflicted files in the report. When the branch is already on the remote, whoever pushed it, the rebase rewrites it. Never force-push it yourself: file the ready report with `--force-push --head <sha>`, and your machine mate pushes it with `sous task push --force-with-lease`, which fails if anyone else pushed there since.
9. **Verify on the real thing.** Run the tests, type checks and lint of the files and packages you changed and of those that use them, and each command of the brief's `verify` list that is no full suite, from the worktree root. Leave each full suite to the reviewer with `left` in the answer to the check that asks for it. You can leave it only when the check names the whole command, its nx target (such as `sous:test`) or every verify command; a check that names one test does not allow it. Run a full suite yourself only when the change reaches so far that a smaller choice would not show a fault, such as a shared library or the test set-up, and say why in the report. Then check the done condition itself against the running code: run the CLI, call the endpoint, or drive the screen with the app's verify skill when the repo has one. A build that compiles proves nothing about the feature. When a check cannot run, say so in the report. Do not count it as a pass.
10. **Report.** Run the tests of your change once more when the content changed since step 9, then file `sous task report "$SOUS_TASK_ID" --status ready --head <sha> --summary "..." --evidence "..." --checks @<file>`, with one answer per done check. You never push or open a PR: your machine mate runs `sous task push`.
11. **Stop.** Do not merge, do not watch the PR, and do not remove the worktree. The engine lands the work after review and cleans up.

### Decisions

Decide a choice yourself only when the brief, the repo's patterns or the code settle it. Record each one with `sous task note "$SOUS_TASK_ID" "decision: <what you chose>, because <why>. To reverse: <how>"`, so it reaches the morning digest. Never decide these yourself. Ask with `sous task ask`, giving the question, the real options and your recommendation, and wait for the answer. Report `blocked` only when the answer leaves you nothing to act on:

- a change outside the brief's scope, or a goal that grew
- a product choice the brief leaves open, where either answer changes what the owner gets
- anything irreversible: a production change, a message sent, money spent, data deleted, a force-push other than the lease push your machine mate runs after steps 7 and 8

### Rerun after a failed landing

When the task is a rerun because the landing rebase conflicted (`rebase-merge` prepare exit 3), follow "Rerun after a landing conflict" in the `rebase-merge` skill instead of building again: ask your machine mate for a fetch as in step 8, run `git rebase --reapply-cherry-picks origin/<base>`, resolve, run the tests of your change, and report the new head with the conflicted files listed. Use only that section, not the script, and never force-push yourself.

### Timebox

The brief's `timebox` is a hard stop. When it runs out, or your inbox says "timebox reached, report what you have", commit what works and file `--status partial` with what is done, what is left and the evidence so far. Do not run on. When the doorbell `[sous] inbox` arrives, read it with `sous inbox --agent "task-$SOUS_TASK_ID"` and acknowledge the events you handled with `--ack <seq>`.

## Done when

All of these hold, and anyone can check them:

- `sous task show "$SOUS_TASK_ID" --full | jq -r .state` prints `ready` or a later state (`reviewing`, `landing`, `landed`, `waiting`).
- `.report.head` equals `git rev-parse HEAD` in the worktree.
- `.report.evidence` lists each test, type check and lint command you ran on your change with its exit code and output, each one exited 0, and each full suite is left to the reviewer with `left`.
- `git diff --ignore-submodules=none --name-only "origin/<base>...HEAD"` lists only paths inside `scope.write`, and none inside `scope.deny`.
- `git log --oneline "origin/<base>..HEAD"` prints exactly one commit.

## Verify commands

Run these from the worktree root. `<base>` comes from the brief.

```sh
sous task show "$SOUS_TASK_ID" --full | jq '.brief.verify[]'        # the brief's verify list; run those that are no full suite, leave the full suites to the reviewer
git status --short --ignore-submodules=none                   # empty: everything is committed
git diff --ignore-submodules=none --name-only "origin/<base>...HEAD"   # every path is in scope
git log --oneline "origin/<base>..HEAD"                       # exactly one commit
git rev-parse HEAD                                            # the same SHA as .report.head
sous task show "$SOUS_TASK_ID" --full | jq '{state, report}'
```

## Known pitfalls

- **Ending the turn without a report.** While the task is open, the Stop hook blocks your turn from ending. After three blocks it lets one stop through and the engine marks the task stale. File a report, even `blocked` or `partial`, before you stop.
- **Your own claim is not evidence.** The reviewer runs every verify command in full in a fresh session, and only that run counts. Paste the commands you ran and their real output, and make sure they run from the worktree root with no setup that only your session had.
- **Widening the scope.** A refactor you noticed, a dependency bump or a fix to nearby code is a follow-up. Put it in the report summary as a proposal, not in this diff. A lesson about the repo or this runbook is also a follow-up, proposed as its own PR.
- **Working around a block.** When the sandbox or the path guard refuses a write, report it; never work around the block.
- **A write under `.claude` or git hooks.** When the guard floor refuses a write under a `.claude` folder or a git hooks folder (`.husky`, `.githooks`) inside your brief's write paths, do not ask the owner and do not work around it. Put the new content in a file in your worktree's `tmp` folder, never committed, and run `sous task butler "$SOUS_TASK_ID" --path <each blocked path> --why "<what to write there, and the file that holds it>"`. For an owner-approved brief, sous starts a butler helper on your branch, in your worktree, with no new Approve; carry on when your inbox says it committed, and your squash takes its commit in. When sous refuses (a path outside your brief or those folders, a brief the owner did not approve, an irreversible action), ask with `sous task ask` as before (D-auto-butler).
- **Installing tools.** Never install a tool or run `nix-rebuild`. When a tool is missing, ask with `sous task ask`, naming it, and wait; report `blocked` only when the answer leaves you nothing to act on.
- **Merging.** Never run `gh pr merge`, push to the base branch, or run the `rebase-merge` skill, except its "Rerun after a landing conflict" section on a rerun after a failed landing. The engine lands the work.
