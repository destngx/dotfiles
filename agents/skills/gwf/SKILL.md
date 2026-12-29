---
name: gwf
description: Work in a gwf worktree for any task that writes files in a git repo. Use before the first edit, commit or branch for a fix, feature, refactor, rename, config or docs change, in any repo. Not for questions, reviews or read-only investigation that change no file.
---

# gwf

Every task that writes files in a git repo runs in its own worktree, made with `gwf`. Several sessions work in the same repos at once, and a worktree per task keeps their changes apart. Read-only work, such as answering a question or reviewing a diff, needs no worktree.

## Repo rules come first

Read the repo's `AGENTS.md` before you start. When it has its own worktree rules, as the monorepo's "Git Worktrees" section does, follow those rules where they differ from the steps below.

## Steps

1. **Check where you are.** Run `gwf ls` and `git status`. If the checkout has uncommitted changes that are not part of your task, leave them alone and do not edit next to them.
2. **Create the worktree.** Run `cd "$(gwf create <branch> <base>)"`. Take the branch and base from your brief or the user. When none is given, name the branch in the repo's style, or `<type>/<topic>` (for example `fix/rounding-total`) when the repo has none, and leave out the base so `gwf` uses origin's default branch. Branch names, commits and PRs never carry an agent name or marker. `gwf` puts the worktree at `<repo>-worktrees/<topic>` and prints its path.
3. **Check the branch is yours.** When `gwf` says the branch is already checked out somewhere, it prints that worktree's path. Work there only when your brief or the user named that worktree. Otherwise another session owns it, so stop and ask.
4. **Check the setup ran.** After it creates a worktree, `gwf` runs the repo's `.gwf/setup`, which installs dependencies, once the owner has trusted it. When `gwf` prints `skipped untrusted .gwf/setup` or `.gwf/setup failed`, stop and report it with the command the owner runs from the worktree: `gwf trust`. Do not install dependencies another way and do not run the setup script yourself.
5. **Work only in the worktree.** Edit, build, test and commit there. Use paths inside it, and never write to the primary checkout or another worktree.
6. **Clean up after the merge.** Only once the branch is merged, run `gwf rm -y -D <branch>` from the primary checkout. It removes the worktree, deletes the merged branch and prunes. Before the merge, leave the worktree in place.

## Worktrees gwf does not trust

`gwf` runs with the user's rights and another session may have written the worktree, whose git config could name any program. So `gwf gc` never offers, and `gwf rm -y` skips with the reason, a worktree that:

- **holds another repo**: a `.git` in any case of letters below its root, such as an initialized submodule, a clone, or a package that ships one. Clear it with `git submodule deinit <path>`, or move the clone out of the worktree.
- **has a `.git` that is not the pointer git wrote**: it was replaced or lost, or it holds a relative path (`worktree.useRelativePaths`). From the primary checkout, `git worktree repair --no-relative-paths <path>` mends a relative path and `git worktree repair <path>` a lost file. Any other case is a change by a session, so ask the user.
- **has a changed record in git's own folder** (`commondir`, or a `config.worktree` that sets more than a sparse checkout), or **cannot be searched** because a folder in it is not readable.

Clear only what your own session made, else report the message. Run `gwf` from the primary checkout when a worktree lies outside `<repo>-worktrees` and the repo itself, as with `GWT_ROOT`: from inside such a worktree it has to believe the `.git` there. The interactive `gwf rm` shows no status for such a worktree and only asks whether to force the removal.

`gwf rm -y` takes a path, a branch or a folder name. When a name fits more than one worktree it refuses and lists them: pass the path of the right one. With `-D` it also skips a worktree whose branch a second worktree has checked out, since git cannot delete that branch.

## When gwf refuses

`gwf` refuses on purpose: it skips a worktree with uncommitted changes or one that another process uses, keeps a branch that is not fully merged or has a merge commit that is not on the base (git cannot tell whether work made inside that commit landed, so this also keeps a branch that GitHub squash-merged), and will not create over an existing path. Report the refusal and its message. Never force past it with `git worktree remove --force`, `git branch -D`, `rm -rf` or by editing in another checkout. The interactive forms, `gwf rm` without `-y`, `gwf gc` and `gwf trust`, are for the owner. A sous machine mate cleaning up a finished task follows its charter instead: when `gwf rm -y -D` skips, it asks sous with `sous run pr-manage action=remove-local branch=<branch>`, which forces the removal only when git shows all the branch's work on its base (D-forced-cleanup-on-base), and escalates a refusal.
