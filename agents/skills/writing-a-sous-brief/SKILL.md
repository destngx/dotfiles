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
- Hard rule: a dotfiles draft bound for GitHub always carries `--machine destnguyxns-macbook-air`, with base `main`. Sous makes the worktree at the base string as written. On the mini, base `main` is the local main with the private host commit, so the branch would carry that commit, and `--base origin/main` breaks the Behind count, landing and the brief text. t-20261221-ngyr72 went to the mini without the flag and started from the private commit.
- Work in dotfiles on the mini only for the mini's private host commit, which is never pushed.
- changing-sous-allowed-sites routes allowed sites and read-only commands the same way.

## 2. Done checks and verify commands are provable before landing

The worker proves every check but a full suite in its own sandbox at its own head. A check on `origin/main`, a merged PR, a deploy or `gh` cannot pass before landing, and the worker holds no GitHub credential. Write what the branch shows instead.

Put the full suites in a check of their own, such as `N. command: pnpm nx run sous:test exits 0; the reviewer runs it`. The worker can leave a full suite to the reviewer only when the check names the whole command, its nx target (such as `sous:test`) or every verify command; a check that names one test does not allow it. The worker leaves that check to the reviewer and proves the others with the tests of its change. Never ask the worker for a full run.

A task that carries existing commits checks its branch:

```sh
git log --oneline origin/main..HEAD                # exactly one commit
git diff --ignore-submodules=none <source commit> HEAD -- <paths>   # empty: the carried change is all there
```

t-20261215-k9yvd7 checked state that exists only after landing. The reviewer could not pass it, and the review looped.

## 3. Write paths cover every file the change touches

- When documented behaviour changes, add the app's docs folder (`docs/<app>/`) to `--write`.
- For carried commits, take the file list from each commit: `git show --ignore-submodules=none --stat <commit>`. Every path in it goes in `--write`.

t-20261215-k9yvd7 carried a commit that touched `sous/config.toml`, and the brief left that file out.

## 4. Ask the owner at the reviewer's first flag outside the write paths

When a reviewer flags a file outside the write paths, ask the owner at the first flag. Record the answer with `sous task answer <id> "<answer>" --words "<the owner's exact words>"`. An answer given with `--brief` or `--rule` does not reach the reviewer, so it flags the file again.

t-20261215-fywtx8 was flagged three times.

## 5. One brief, one branch, one PR

A brief names one `--branch` and lands as one PR. Work on two branches is two briefs.

The first run of t-20261215-k9yvd7 put two branches in one brief.

## 6. One commit on the base, unless the requirement names more

A branch lands as one commit on the base by default, and its done check asks for exactly one. Sous refuses a ready report when the branch holds more than the brief allows.

When the owner's requirement asks for several commits, such as a staged lab with one commit and one pushed run per stage, the brief names the count with `sous draft save --commits N`. Its done check asks for exactly N: `git log --oneline origin/main..HEAD` shows N commits. The report lists each stage's commit and its run. Never end such a task as partial for its commit count.

t-20261218-e36v22, the Semgrep lab, asked for "three commits, one per stage". Its brief allowed only one, so the worker could only report partial and the owner had to decide.

## 7. Name the apply order when units depend on each other

A change can span several apply or deploy units: OpenTofu stacks, Kubernetes manifests or ArgoCD apps, services, migrations, IAM or secrets and what uses them. When one unit's apply needs another's, such as an IAM permission another stack's apply uses, a done check asks for an `Apply order` list in the PR description and the report: numbered, dependencies first, each with why it goes there. Name the order in the check when you know it; otherwise the check asks the worker to find it. A single-unit change adds nothing.

ops-infras PR 265 (t-20261218-q86uzi) changed an IAM stack and a network stack whose apply needs the new permissions. Nothing named the order, and the owner worked it out while applying.

## 8. A fix names the root cause and covers the whole kind of case

A brief that fixes something states in its context:

- the root cause, apart from the symptom, and how it is known
- the other cases the same cause produces
- why this fix, and not a simpler design in which the problem cannot occur
- what stays uncovered

When the records cannot prove the cause, send a read-only lookup first, or mark the cause as a guess and make proving it the first done check. The done list has a test for the whole kind of case, not only the reported one. The Approve message shows the cause and the coverage. For a small bug with one clear cause, one line covers all of this.

On 2026-12-23 a draft made a word search smarter, when the root cause was that sous searched the text of a report at all. The better brief came only after the owner asked whether that was the root issue and whether the fix covered more than the one case.

## Before you show the draft

- [ ] One repo. No `--allow-write` of a second repo whose change goes to GitHub; that change has its own draft in the same Approve.
- [ ] A dotfiles draft bound for GitHub carries `--machine destnguyxns-macbook-air` and base `main`.
- [ ] One `--branch` and one PR.
- [ ] Every done check and `--verify` can run in the worker's sandbox at its head, with no `origin/main` state, merged PR, deploy or `gh`.
- [ ] Carried commits: the done list has the `git log` and `git diff` checks above, and `--write` holds every path from `git show --ignore-submodules=none --stat`.
- [ ] `--write` includes `docs/<app>/` when documented behaviour changes.
- [ ] One commit on the base by default. When the owner's requirement asks for N commits, the brief has `--commits N` and a done check for exactly N commits.
- [ ] A change across apply or deploy units that depend on each other has a done check for the `Apply order` list, with the order or a request to find it.
- [ ] A fix: the context has the root cause and how it is known, the other cases, why not a simpler design, and what stays uncovered. The done list tests the whole kind of case, and the Approve message shows cause and coverage.
