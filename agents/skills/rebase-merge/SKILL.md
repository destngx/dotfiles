---
name: rebase-merge
description: Land a feature branch on main locally with linear history as exactly one commit - squash the branch to one commit, rebase it onto origin/main, fast-forward main to it (no merge commit), push, watch the deploy, then remove the worktree and branch. Use whenever the user asks to merge finished work into main, in any wording - "merge", "merge it", "merge rebase", "rebase-merge", "proceed merge", "merge no ff" (main takes no merge commits, so no-ff requests land here too), "commit push and merge" (commit first, then run this skill) - or to land a branch/PR on main without the GitHub merge button. Not for merging main into a feature branch.
argument-hint: '[branch] (defaults to the current branch)'
---

# Rebase merge to main

Lands a branch on `main` the way GitHub's "Rebase and merge" would, but from the local checkout. `main` only
fast-forwards: the repo ruleset rejects merge commits ("Merge commits are not allowed in this repository"), so
`git merge --no-ff` is never used, even when the user says "no ff". Every branch lands as exactly one new commit on
`main` (or `develop`, or whichever base it targets), so a branch with more than one commit is squashed first. The
user asking for a rebase merge (by slash command or in plain words such as "merge rebase") is their approval to
push to `main`, to force-push the feature branch with `--force-with-lease`, and to delete the branch (local and
remote) and its worktree once the merge and deploy are verified.

Branch: `$ARGUMENTS`, or the current branch when empty.

The base branch is the repo's default branch (`origin/HEAD`), or `main` when origin has none set. When the user
names another base ("merge it into release"), pass `--base <branch>` to prepare, land and cleanup. Every step
below that says `main` means the base. Each of those three steps prints `base=<branch>` first, so check that it is
the branch you meant.

When the request also asks for a commit ("commit push and merge"), commit the finished work in the branch's
worktree first, then start at step 1. The script pushes the branch itself, so do not push by hand.

`scripts/rebase-merge.sh` (installed at `~/.agents/skills/rebase-merge/scripts/rebase-merge.sh`) runs every git, gh
and Vercel command except the squash in step 1, whose commit message is yours to write. Do not run the other steps
by hand. Each subcommand prints `key=value` lines and exits with a code that says what to do next. Your part is the
decisions between subcommands: which checks to rerun, whether the live site is right, and which leftover processes
to stop. The header of the script lists every exit code.

Run it exactly as written below, from a checkout's root, with no `cd` or env prefix in the same command. This is a
global skill, so each repo grants the push permission in its own `.claude/settings.json` with the allow rule
`Bash(bash ~/.agents/skills/rebase-merge/scripts/rebase-merge.sh *)`. That rule is the permission to push to `main`.
When a repo has no such rule, the push asks the user first. The monorepo's `main` ruleset rejects force pushes and
deleting `main` on the server. The script's tests are in `scripts/rebase-merge.test.sh`. Run them with `bash` after
changing the script.

### Which folder it works in

By default prepare, land and cleanup find the worktree by its branch. Any session can point the `HEAD` of its own
worktree at that branch, so when you know the folder, name it: `--worktree <path>`. The script then works in that
folder alone and refuses (exit 2) when the branch is checked out in another one instead. Without the option it
refuses when more than one worktree is on the branch, and lists them. With the option prepare and land go on in the
folder you named; cleanup still stops (exit 8), because git cannot delete a branch that a second worktree is on.

Run it from the primary checkout when the worktree is not in a place of `gwf` (`<repo>-worktrees/<dir>`) or inside the
repo, for example with `GWT_ROOT` set. In those two places the script finds the repo by the place of the folder you
call it from. Elsewhere it has to believe the `.git` there, which another session may have changed.

### Which worktrees it refuses

The script runs with the user's rights, outside any sandbox, and another session may have written the worktree. git
starts the programs that a repo's config names, so a repo inside the worktree, or a swapped `.git`, could run
anything. prepare, land and cleanup therefore check the folder before they touch it and exit 2 with
`refusing <path>` and the reason. Nothing was changed. The same check is in `gwf gc` and `gwf rm`.

| Reason in the message | How to clear it |
| --- | --- |
| `it holds another repo, <path>`: a `.git` in any case of letters below the root, such as a submodule that was initialized, a clone, or a package in `node_modules` that ships one | `git submodule deinit <path>` for a submodule, move a clone out of the worktree, delete the package's `.git` or install again |
| `its .git is not the pointer git wrote`: the `.git` at the root was replaced or lost, or holds a relative path (`worktree.useRelativePaths`) | A relative path: `git worktree repair --no-relative-paths <path>` from the primary checkout. A lost file: `git worktree repair <path>` from there. Anything else: a session changed it, so ask the user |
| `commondir does not name the repo` or `config.worktree sets more than a sparse checkout` | A session changed git's own record of the worktree. Ask the user |
| `it could not be searched for other repos` | Make the folder readable. `find <path> -mindepth 2 -iname .git` names it |

Clear only what your own session made. When you did not make it, report the message and ask: it may be another
session's work, or an attempt to run something. Never run git, not even `git status`, in a refused worktree outside a
sandbox, since that is what the check prevents.

Hooks: when the repo's hooks path (`core.hooksPath`) lies inside the worktree, such as `.husky`, the script does not
run those hooks and prints `hooks_off=<path>`. Run the checks they hold yourself. That holds for a path through a
symlink, a relative path, and one below a file of the worktree too. Hooks of the user and of the primary checkout do
run. A hooks path where no folder is, such as one below a file, holds no hooks: sous turns hooks off that way, and the
script goes on without any. When git cannot resolve the path for another reason, the script stops with git's message.

## Steps

1. **Squash to one commit.** The branch lands as one commit, so squash it before prepare rebases it and the land
   fast-forwards `main` to it. In the branch's worktree, with `main` read as the base:

   ```sh
   git fetch origin
   git log --oneline origin/main..HEAD
   ```

   When it lists more than one commit, or its only commit is a merge commit
   (`git log --merges --oneline origin/main..HEAD` prints it), squash the branch into one plain commit:

   ```sh
   git reset --soft "$(git merge-base origin/main HEAD)"
   git commit
   ```

   The message is one conventional commit in the repo's style that names the whole change, such as the PR title.
   It carries no agent name, no task ID and no `Co-Authored-By` or generated-by line. When it lists exactly one
   commit and that is no merge commit, skip the squash. The squash rewrites a pushed branch, and prepare pushes it
   with `--force-with-lease`.

2. **Prepare.** From the branch's worktree (or from anywhere, naming the branch):

   ```sh
   bash ~/.agents/skills/rebase-merge/scripts/rebase-merge.sh prepare [branch] [--base <branch>] [--worktree <path>]
   ```

   It refuses a dirty worktree, a branch with no commits and a branch in the primary checkout (exit 2). A change
   to `go.work.sum` alone does not count: Go rewrites it whenever a build downloads a module, so the script restores
   it and prints `discarded=<path>`, here and in cleanup (the worktree and the primary checkout). It
   rebases onto `origin/main` with `--reapply-cherry-picks` and pushes the branch with `--force-with-lease -u`. The
   push lets GitHub mark the PR merged, and lets `git branch -d` in cleanup check against the pushed copy. A commit
   already on `main` is replayed and dropped when it turns out empty, so it can conflict where a plain rebase
   skipped it.
   - Exit 2 means a precondition failed. Report it. For uncommitted changes, ask the user to commit first. A
     staged submodule counts even when `.gitmodules` hides it: the message says how to put one back that nobody
     changed. For `refusing <path>`, see "Which worktrees it refuses" above.
     For a merge commit on the branch, go back to step 1: the squash keeps the work made inside it, such as a solved
     conflict, and the rebase would drop it.
   - Exit 3 means the rebase conflicted. The script aborted it, so the branch is unchanged. Report the
     `conflict=` files and stop. Do not resolve conflicts silently. The fix is a rerun of the task, which follows
     "Rerun after a landing conflict" below.
   - `commits=` must be `1`. Any other count means the squash in step 1 was skipped. Go back to step 1, and do not
     land.
   - `rewritten=yes` means `main` moved and the commits changed. Decide which checks the new base affects (the
     tests, lint and build of the projects the branch touches, plus any project that `main`'s new commits change
     under it). Run them in the worktree before landing. Fix or report failures, and do not land a red branch.

3. **Land.**

   ```sh
   bash ~/.agents/skills/rebase-merge/scripts/rebase-merge.sh land [branch] [--base <branch>] [--worktree <path>]
   ```

   It pushes the branch tip to `main`. The push is a fast-forward or nothing, because there is no force. Then it
   checks that `origin/main` equals the tip and waits for the PR to show `MERGED`.
   - Exit 4 means `origin/main` moved after prepare, or another session's push to `main` landed during this one
     (GitHub answers that with `cannot lock ref`). Go back to step 2.
   - Exit 5 means a ruleset rejected the push (for example, required reviews or status checks). Report the exact
     message and stop. Do not try to bypass it.
   - `pr_state=OPEN` after the retries usually means GitHub is slow. Check again with
     `gh pr view <branch> --json state` before reporting it.

   - `sous_update=<sha>` means the landing changed sous on the default branch. A merge made outside a sous task
     asks no machine to update, so start the update now, from the primary checkout:
     `sous update start <sha> --words "<the user's words that asked for this merge>"`. It prints `started:` (this
     Mac's machine mate updates, then the other machines are asked) or `current:` (nothing to update); both are
     fine. Any other answer is a refusal with its reason: report it, and never run the self-update steps by hand.

   Keep `old_main` and `vercel_apps` from the output for the next steps.

4. **Watch the deploy.** If `vercel_apps` is empty, go to step 5.

   ```sh
   bash ~/.agents/skills/rebase-merge/scripts/rebase-merge.sh deploy
   ```

   For each app with a `vercel.json`, it waits for the production deployment of the new `main` SHA. It uses the
   Vercel CLI read-only (it never runs `vercel link`). `SKIPPED` means the app's ignored build step found the app
   unaffected, which is fine. Exit 7 means a deploy failed (the build log is on stderr) or never finished. Exit 2
   means `vercel` is not on PATH. In that case, ask the user instead of installing it.

   For each `READY` app, check the live site yourself. Find the routes the change affects
   (`git diff --ignore-submodules=none --name-only <old_main>..origin/main`). Open them on the production domain, and confirm that they
   return 200 and show the change. If the deploy failed or the site is wrong, stop, report it, and skip cleanup,
   so the worktree stays available for a fix.

5. **Clean up.** Only after the merge is verified and the deploy (if any) is good. First `cd` to the primary
   checkout, so your shell is not inside the worktree being removed:

   ```sh
   bash ~/.agents/skills/rebase-merge/scripts/rebase-merge.sh cleanup <branch> [--base <branch>] [--worktree <path>]
   ```

   It refuses a branch that is not on `origin/main` (exit 6). It stops the worktree's Nx daemon and prints
   `nx_daemon_stopped=<pid>`: a process of the same user that the system shows as an Nx daemon with its folder
   inside the worktree. It never runs the worktree's own `nx`. It then runs `gwf rm -y -D <path>` (or
   `git worktree remove` and `git branch -d` without `gwf`), and deletes the remote branch. It pulls the primary checkout only when it is on `main` and clean. Otherwise it prints
   `pulled=skipped`, because another session is working there. Ignored files (`node_modules`, build output) go
   with the worktree, which is expected.
   - Exit 2 with `refusing <path>` means the worktree failed the check, and all of it is still there. See "Which
     worktrees it refuses" above.
   - Exit 8 means `gwf rm` skipped the worktree, or a second worktree is on the branch, which the message names. For each process holding it, the script prints
     `in_use=<pid> cwd=<dir> command=<command>`. Stop a process only if your own runs started it from this
     worktree's path (a dev server, a test engine). Then rerun cleanup. Never stop the user's processes or
     anything running from the primary checkout. If the worktree has uncommitted changes, or a process is not
     yours, report it. Never force-remove the worktree or use `git branch -D`. For a sous task, the machine
     mate later asks sous to force it out with `sous run pr-manage action=remove-local branch=<branch>`, which
     runs only when git shows all the branch's work on its base (D-forced-cleanup-on-base).
   - Exit 6 from the pull means `--ff-only` failed. Report it. Never merge or rebase the primary checkout.
   - Exit 1 with `git fetch origin failed` or `checking origin/<branch> failed` means git could not reach origin.
     The script sets SSH timeouts, so a stalled connection fails within about a minute instead of hanging. Rerun
     cleanup. It also works after the local branch is gone, using origin's copy, and deletes what is left. Never
     delete the remote branch by hand.

   When the branch was rerun after a landing conflict ("Rerun after a landing conflict" below), the rerun pushed
   its head to `<branch>-rebased` (or `<branch>-rebased-<n>`) and opened a PR from it, and cleanup `<branch>` does
   not touch those. List them with `git ls-remote --heads origin '<branch>-rebased*'`, then for each one run
   cleanup with that name (the script handles a branch with no local copy). Then close every PR from `<branch>`
   or one of those branches that `gh pr view <name> --json state` does not show as `MERGED`, with
   `gh pr close <name> --comment "Landed on main from <branch>."`. Exit 6 for a `-rebased` branch is read by
   which rerun pushed it:
   - A branch that a later rerun replaced (any but the highest-numbered one) always exits 6. Its tip is the
     rebase that conflicted again on the next landing, so it is never on `main`. That is expected, not a failure.
   - The newest one (`<branch>-rebased` alone, or the highest `<n>`) exits 6 only when prepare rewrote the
     commits after the rerun, because `main` moved again.

   Either way, close its PR with the rest and leave the branch. Never delete it by hand: an unmerged branch is
   data, so report each one left behind (name, tip SHA and which of the two cases it is) and let the owner decide
   whether to delete it.

6. **Report.** The new `main` SHA, the one landed commit (`git log --oneline <old_main>..origin/main`), the PR state,
   the `sous update start` answer when there was one, the deploy URL and status, what the live check covered, what was cleaned up, and whether the primary checkout was
   pulled.

## Done when

- `git log --oneline <old_main>..origin/main` prints exactly one commit, with `old_main` from the land output: the
  branch landed as one new commit on `main`.
- `origin/main` equals the branch tip that land pushed, and the PR shows `MERGED`.
- The deploy of every app in `vercel_apps` is `READY` or `SKIPPED`, and the live check passed.
- The worktree, the local branch and the remote branch are gone, or the report names what was left and why.

## Rerun after a landing conflict

When a landing stopped at prepare with exit 3, the branch is unchanged and the task is rerun to fix the conflict.
The rerun worker (a sous worker running `feature` or `bug-fix`) does this in the branch's worktree, by hand, not
with the script: prepare force-pushes the branch, and a rerun never force-pushes.

1. **Fetch.** `git fetch origin`.
2. **Rebase.** `git rebase --reapply-cherry-picks origin/main` (or the brief's base). A plain rebase drops a commit
   whose change to a submodule that `.gitmodules` hides is not on `main`. Write down every file git reports as
   conflicted.
3. **Resolve.** Resolve each conflict so that both `main`'s change and the branch's change survive. When the two
   cannot both hold, or the right answer is a product choice, stop and ask (`sous task ask`) instead of picking a
   side. Then `git add` the file and `git rebase --continue`. Never use `-X ours`, `-X theirs` or
   `git checkout --ours/--theirs` to make a conflict go away.
4. **Verify.** Run the tests of your change and of the files the conflict touched, from the worktree root. The
   reviewer runs every verify command in full at the new head. Do not report a red branch.
5. **Push without force.** The rebased branch no longer fast-forwards from its pushed copy, so it cannot go onto
   the old branch name without a force. Keep the local branch name and push the rebased head to a new remote
   branch, leaving the old one alone. The new name is the first of `<branch>-rebased`, `<branch>-rebased-2`,
   `<branch>-rebased-3` and so on that origin does not have yet, because an earlier rerun may already hold
   `<branch>-rebased` and a push onto it would need a force too:

   ```sh
   new=<branch>-rebased; n=1
   while git ls-remote -q --exit-code --heads origin "$new" >/dev/null; rc=$?; [ "$rc" -eq 0 ]; do
     n=$((n + 1)); new=<branch>-rebased-$n
   done
   [ "$rc" -eq 2 ] && git push -u origin "HEAD:refs/heads/$new"
   ```

   `git ls-remote --exit-code` exits 2 when origin has no such branch. Any other non-zero exit is a network or auth
   error, so the push does not run: stop and ask rather than guess a name. Whoever pushes for the task runs it: the worker through
   `opening-a-pr`, or the machine mate when the brief says the worker does not push, in which case the worker
   names the old branch and says that the push goes to a new branch picked this way. Never `--force` or
   `--force-with-lease`.

   A worker that follows `opening-a-pr` reads `<branch>` as `$new` (the name picked above) in its push, PR and
   done steps:
   - step 7 pushes with the commands above, not `git push -u origin <branch>`
   - step 8 checks `gh pr view "$new"` and opens a new PR with `gh pr create --base <base> --head "$new"`. It never
     reuses an older PR, whose head is the old branch or an earlier rerun's branch.
   - the done checks compare `git ls-remote origin "refs/heads/$new"` with `git rev-parse HEAD`

   Leave the old PRs and branches as they are. The lander removes them after landing (step 5 above).
6. **Report.** The new head SHA (`git rev-parse HEAD`), the new branch name and that it replaces the old one, the
   new PR URL and the old PR it replaces, the list of conflicted files with one line each on how it was resolved,
   and the verify output. A conflict that the report does not list counts as resolved silently.
