---
name: bug-fix
description: Fix a reported bug as a sous worker. Reproduce it, prove the cause with evidence, commit a failing check before the fix, then squash to one commit and file the report. Use when a sous brief (SOUS_TASK_ID is set) asks to fix broken, wrong or regressed behaviour, such as "fix the rounding bug in the portfolio total" or "market-data-server returns stale quotes after midnight, fix it". Not for new behaviour (feature), for finding a cause without changing code (writing-a-report), or for a monitor alert (investigating-an-alert).
---

<!-- Adapted from the bug-fix playbook (skills/poteto-mode/playbooks/bug-fix.md) and the tdd skill in pstack, https://github.com/cursor/plugins/tree/main/pstack, MIT License, Copyright (c) 2026 Lauren Tan, and from the diagnostic-reasoning skill in firstmate, https://github.com/kunchenguid/firstmate, MIT License, Copyright (c) 2026 Kun Chen. -->

# bug-fix

A sous worker fixes one bug for one task. Every line it ships traces to evidence from running the code. The task ends at ready: one commit on top of its base and a report whose evidence shows the failing check before the fix. Your machine mate pushes the branch and opens the PR. The worker never merges. After a reviewer passes the work, the engine applies the merge rules and lands it or asks the owner.

## When to use it

Use this runbook when `SOUS_TASK_ID` is set and the brief says something is broken, wrong or slower than it was, and asks for a fix. A brief that asks only for the cause goes to `writing-a-report`. An alert from a monitor goes to `investigating-an-alert`, and its fix is a later task.

## Steps

1. **Read the brief.** Run `sous task show "$SOUS_TASK_ID" --full` and read `.brief`: the owner's words, the goal, the repo, the branch and base, the scope, the context, the done condition, the verify commands, the timebox and the forbidden actions. When the context holds an earlier investigation's report, start from its findings and check them, rather than starting over. If the branch or base differs from the brief you were started with, or a field you need is empty, ask with `sous task ask "$SOUS_TASK_ID" "<what is missing or differs>"` and wait; report `blocked` only when the answer leaves you nothing to act on.
2. **Get the worktree with the `gwf` skill.** When `.worker.worktree` names a worktree and your working directory is inside it, stay there. Otherwise run `cd "$(gwf create <branch> <base>)"` with the brief's branch and base. If `gwf` reports a skipped or failed `.gwf/setup`, ask with `sous task ask`, giving the command the owner runs from the worktree, `gwf trust`, and wait; report `blocked` only when the answer leaves you nothing to act on.
3. **Write down the observed behaviour.** Start from what the user sees, not from an error string or a guess about the code. Record the expected behaviour, the observed behaviour, the setup, the inputs and how often it happens.
4. **Reproduce it yourself.** Drive the real path the user takes: the CLI command, the HTTP call, the screen through the app's verify skill. If it does not reproduce, tighten the conditions or add logging until it does. When a faithful repro is not possible or not safe, write down why and use the closest path, and say in the report that it is not the same evidence. Keep the exact repro command, because it becomes the regression check.
5. **Find the cause by elimination.** List the candidate causes. Compare the failing path with a path where the behaviour works, and find the earliest point where they differ in inputs, state, timing or control flow. Read the history of the code with `git log --follow -p -- <file>` and `git blame -L <start>,<end> <file>`. Do not blame the most recent nearby change without evidence. Keep three facts apart:
   - the trigger, the input or event that starts the fault
   - the masking condition, the state, cache, timing or config that hides or exposes it
   - the symptom, what the user sees

   The root cause is what lets the trigger produce the symptom. Keep asking why until a change there would stop the whole kind of case, not only the reported one.
6. **Test the explanation.** Name the smallest change that should flip the outcome if your explanation is right, make it, and record whether the symptom goes away. Name the observation that would prove you wrong, and look for it. Keep results that contradict you in your notes. The explanation must account for both the failing path and the working one. Then search the repo for other places the same cause reaches.
7. **Commit the failing check first.** When the code has a cheap local test path, add the smallest test that encodes the intended behaviour for the kind of case, not only the reported input, run it, and confirm it fails for the reason you found. Commit it on its own, and keep the commit's SHA and the failing output for the report, because step 10 squashes this commit into the fix. When a test would need broad mocks, slow infrastructure or production-only state, keep the repro command as the check instead, and say so in the report. Prefer no new test to a bad test.
8. **Fix the cause.** Make the smallest change the evidence supports, inside the brief's `scope.write` paths, and cover every place the same cause reaches there. When the brief asks for a patch and the root cause lies elsewhere, ask with `sous task ask` before you patch. A change that "might help" is a guess and does not ship. When evidence refutes a guess, revert what it added. Rerun the failing check and confirm it passes. Commit the fix on top of the check, so the check failed against the code before the fix existed. When the fix spans several apply or deploy units and one needs another applied first, such as an IAM permission another stack's apply uses, write the `Apply order`, dependencies first, for the PR description and the report (`opening-a-pr` step 8).
9. **Record progress.** At each hypothesis ruled out and each commit, run `sous task note "$SOUS_TASK_ID" "<one line>"`.
10. **Squash to one commit.** Every PR lands as exactly one new commit on its base. Unless the header of the brief has `Commits: N`: then keep exactly N and do not squash. The squash comes last, after the check commit and the fix commit exist, so the failing check still came first and the report keeps the proof. After your last commit, including the commits that fix a reviewer's issues, check that `git status --short --ignore-submodules=none` prints nothing and run `git log --oneline "origin/<base>..HEAD"`. When it lists more than one commit, run `git reset --soft "$(git merge-base origin/<base> HEAD)"` and make one `git commit`. Its message is a conventional commit in the repo's style that names the fix, with no agent name, no task ID and no `Co-Authored-By` line. When a later step changes a file, fold the change into that commit with `git commit --amend` instead of adding a second one. When the branch is already on the remote, whoever pushed it, the squash rewrites it like the rebase in step 11, so file the ready report with `--force-push --head <sha>`.
11. **Rebase onto the latest base.** Before every ready report, including one after a reviewer sends issues back, ask your machine mate for a fetch with `sous task ask "$SOUS_TASK_ID" "Please fetch origin in this task's repo" --short "Get the latest code from GitHub"`, wait for its answer in `sous inbox`, then run `git rebase --reapply-cherry-picks origin/<base>`, so the branch already holds the latest base when it goes to review and landing. `--reapply-cherry-picks` keeps a commit whose change to a submodule that `.gitmodules` hides is not on the base, which a plain rebase drops; a commit already on the base is replayed and dropped when it turns out empty, so it can conflict where a plain rebase skipped it. Your sandbox holds no git credential, so never run `git fetch` yourself: the machine mate runs `git fetch origin` in the task's repo with the owner's credentials and answers with its exit code. When the fetch fails, rebase onto the `origin/<base>` you have and say so in the report. Write down every file git reports as conflicted. Resolve each one so that both the base's change and yours survive, then `git add` it and `git rebase --continue`. Never use `-X ours`, `-X theirs` or `git checkout --ours/--theirs` to make a conflict go away. When the two changes cannot both hold, or the fix is a product choice, ask with `sous task ask` instead of picking a side. Then run step 12 on the rebased head: the tests of your fix and the repro, not the full suites, and list the conflicted files in the report. When the branch is already on the remote, whoever pushed it, the rebase rewrites it. Never force-push it yourself: file the ready report with `--force-push --head <sha>`, and your machine mate pushes it with `sous task push --force-with-lease`, which fails if anyone else pushed there since.
12. **Verify.** Run the tests, type checks and lint of the files and packages you changed and of those that use them, and each command of the brief's `verify` list that is no full suite, from the worktree root. Leave each full suite to the reviewer with `left` in the answer to the check that asks for it. You can leave it only when the check names the whole command, its nx target (such as `sous:test`) or every verify command; a check that names one test does not allow it. Run a full suite yourself only when the change reaches so far that a smaller choice would not show a fault, such as a shared library or the test set-up, and say why in the report. Run the original repro again. Unit tests show that a branch of code behaves, not that the bug is gone.
13. **Report.** Run the tests of your fix and the repro once more when the content changed since step 12, then file `sous task report "$SOUS_TASK_ID" --status ready --head <sha> --summary "..." --evidence "..." --checks @<file>`, with one answer per done check. You never push or open a PR: your machine mate runs `sous task push`. The evidence must hold the check commit's SHA from step 7 with its failing output, and the repro output before the fix and after it, verbatim. It also names the root cause apart from the symptom, the other places the same cause reaches, and which of them the fix covers; say so when it is only a patch. For a small bug with one clear cause, one line covers this.
14. **Stop.** Do not merge, do not watch the PR, and do not remove the worktree.

### Decisions

Decide a choice yourself only when the brief, the repo or the evidence settles it, and record it with `sous task note "$SOUS_TASK_ID" "decision: <what you chose>, because <why>. To reverse: <how>"`. Ask with `sous task ask`, giving the question, the real options and your recommendation, and wait for the answer, when the fix of the reported bug needs a path outside the scope, changes behaviour the owner may rely on, or needs anything irreversible, such as a data migration in production or a force-push other than the lease push your machine mate runs after steps 10 and 11. Report `blocked` only when the answer leaves you nothing to act on.

### Rerun after a failed landing

When the task is a rerun because the landing rebase conflicted (`rebase-merge` prepare exit 3), follow "Rerun after a landing conflict" in the `rebase-merge` skill instead of fixing again: ask your machine mate for a fetch as in step 11, run `git rebase --reapply-cherry-picks origin/<base>`, resolve, run the tests of your fix and the repro, and report the new head with the conflicted files listed. Use only that section, not the script, and never force-push yourself.

### Timebox

When the brief's timebox runs out, or your inbox says "timebox reached, report what you have", stop. Commit what you have and file `--status partial` with the repro, what you ruled out, what is left and the evidence so far. When the doorbell `[sous] inbox` arrives, read it with `sous inbox --agent "task-$SOUS_TASK_ID"` and acknowledge the events you handled with `--ack <seq>`.

## Done when

- `sous task show "$SOUS_TASK_ID" --full | jq -r .state` prints `ready` or a later state.
- `.report.evidence` holds the repro command with its failing output before the fix and its passing output after it, and each test, type check and lint command you ran on your fix with exit code 0; the full suites are left to the reviewer with `left`.
- `git log --oneline "origin/<base>..HEAD"` prints exactly one commit, and `.report.evidence` names the check commit that failed before the fix commit was made, or the report says why there is no separate check.
- `.report.head` equals `git rev-parse HEAD`.
- `git diff --ignore-submodules=none --name-only "origin/<base>...HEAD"` lists only paths in scope.

## Verify commands

```sh
sous task show "$SOUS_TASK_ID" --full | jq '.brief.verify[]'   # the brief's verify list; run those that are no full suite, leave the full suites to the reviewer
git log --oneline "origin/<base>..HEAD"                  # exactly one commit: the check and the fix squashed
<repro>                                                   # the repro command from step 4, passes at HEAD
git diff --ignore-submodules=none --name-only "origin/<base>...HEAD"
sous task show "$SOUS_TASK_ID" --full | jq '{state, report}'
```

## Known pitfalls

- **Fixing the symptom.** A retry, a wider timeout or a null check that hides the fault is not a fix unless the evidence shows the cause is there.
- **Mistaking the masking condition for the cause.** A cache or a race that makes the bug appear only sometimes may not start it. Show which one you changed and why that one.
- **A test that passes before the fix.** If the new test passes on the old code, it does not test the bug. Fix the test before you touch the code.
- **Ending the turn without a report.** The Stop hook blocks your turn while the task is open, and after three blocks the engine marks the task stale. File a report, even `blocked` or `partial`.
- **Widening the scope.** Bugs with another cause, and places outside the write paths that the same cause reaches, go in the report as follow-ups, not in this diff.
- **A write under `.claude` or git hooks.** When the guard floor refuses a write under a `.claude` folder or a git hooks folder (`.husky`, `.githooks`) inside your brief's write paths, do not ask the owner and do not work around it. Put the new content in a file in your worktree's `tmp` folder, never committed, and run `sous task butler "$SOUS_TASK_ID" --path <each blocked path> --why "<what to write there, and the file that holds it>"`. For an owner-approved brief, sous starts a butler helper on your branch, in your worktree, with no new Approve; carry on when your inbox says it committed, and your squash takes its commit in. When sous refuses (a path outside your brief or those folders, a brief the owner did not approve, an irreversible action), ask with `sous task ask` as before (D-auto-butler).
- **Installing tools, or merging.** Never install a tool or run `nix-rebuild`. Never run `gh pr merge`, push to the base branch or run the `rebase-merge` skill, except its "Rerun after a landing conflict" section on a rerun after a failed landing.
