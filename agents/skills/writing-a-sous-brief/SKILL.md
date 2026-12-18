---
name: writing-a-sous-brief
description: Draft a sous brief that a worker can finish and a reviewer can pass the first time, as the sous mate. Keep one repo, one branch and one PR per brief, write done checks and verify commands the worker can prove in its sandbox before landing, give write paths that cover every file the change touches, and ask the owner at a reviewer's first flag outside them. Use before sous draft save or sous handoff, when the owner asks for work ("make a task to...", "draft the brief for...", "send this to a worker"), when a sous change also needs dotfiles text, or when a reviewer flags a file outside a task's write paths. Not for answering a worker's question from the brief (recovering-a-stuck-worker), not for bringing a decision to the owner (decisions-and-the-digest), and not for which repo holds an allowed site (changing-sous-allowed-sites).
---

# writing-a-sous-brief

A brief is the only thing a worker and its reviewer know about the task. A gap in it costs a whole run. On 2026-12-15 five briefs went wrong in five ways: commits stranded on the mini, a review that looped, a file left outside the write paths, a reviewer's flag raised three times, and two branches in one brief. Rules 1 to 5 each come from one of them.

Read this before every `sous draft save` or `sous handoff`, and check the draft against the list at the end.

## 1. One brief, one repo

Never `--allow-write` a second repo whose change goes to GitHub. A hand-over carries only the task's own branch, so a commit in a second repo stays on the Mac that made it. t-20261215-ipatjc and t-20261215-dih6kn could also write dotfiles, and their dotfiles commits stayed on the mini.

- A sous change that also needs dotfiles text bound for GitHub (an `agents/skills` runbook, the shared `sous/config.toml`) is two drafts, shown to the owner in one Approve.
- The dotfiles draft runs on the Air (`--machine destnguyxns-macbook-air`) on a branch from `origin/main`.
- Work in dotfiles on the mini only for the mini's private host commit, which is never pushed.
- changing-sous-allowed-sites routes allowed sites and read-only commands the same way.

## 2. Done checks and verify commands are provable before landing

The worker proves every check in its own sandbox at its own head. A check on `origin/main`, a merged PR, a deploy or `gh` cannot pass before landing, and the worker holds no GitHub credential. Write what the branch shows instead.

A task that carries existing commits checks its branch:

```sh
git log --oneline origin/main..HEAD                # exactly one commit
git diff <source commit> HEAD -- <paths>           # empty: the carried change is all there
```

t-20261215-k9yvd7 checked state that exists only after landing. The reviewer could not pass it, and the review looped.

## 3. Write paths cover every file the change touches

- When documented behaviour changes, add the app's docs folder (`docs/<app>/`) to `--write`.
- For carried commits, take the file list from each commit: `git show --stat <commit>`. Every path in it goes in `--write`.

t-20261215-k9yvd7 carried a commit that touched `sous/config.toml`, and the brief left that file out.

## 4. Ask the owner at the reviewer's first flag outside the write paths

When a reviewer flags a file outside the write paths, ask the owner at the first flag. Record the answer with `sous task answer <id> "<answer>" --words "<the owner's exact words>"`. An answer given with `--brief` or `--rule` does not reach the reviewer, so it flags the file again.

t-20261215-fywtx8 was flagged three times.

## 5. One brief, one branch, one PR

A brief names one `--branch` and lands as one PR. Work on two branches is two briefs.

The first run of t-20261215-k9yvd7 put two branches in one brief.

## 6. One commit on the base, even for a staged lab

A done check never asks for more than one commit on the base. Sous refuses a ready report when the branch holds more than one.

A lab or demo branch that needs several pushes, one workflow run per stage, tells the stages apart by the pushed run of each stage, not by commits left on the branch. The report lists each stage's run with its commit. The final ready report is on the one squashed commit. When the stage commits must stay, the brief says the task ends as partial.

t-20261218-e36v22, the Semgrep lab, asked for "three commits, one per stage", so the worker could only report partial and the owner had to decide.

## Before you show the draft

- [ ] One repo. No `--allow-write` of a second repo whose change goes to GitHub; that change has its own draft in the same Approve.
- [ ] One `--branch` and one PR.
- [ ] Every done check and `--verify` runs in the worker's sandbox at its head, with no `origin/main` state, merged PR, deploy or `gh`.
- [ ] Carried commits: the done list has the `git log` and `git diff` checks above, and `--write` holds every path from `git show --stat`.
- [ ] `--write` includes `docs/<app>/` when documented behaviour changes.
- [ ] No done check asks for more than one commit on the base. A staged lab lists each stage's pushed run and commit in the report, and ends on one squashed commit or says it ends as partial.
