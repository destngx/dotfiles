#!/usr/bin/env bash
# Tests for rebase-merge.sh. Each case builds a bare origin, a primary checkout on main and a feature worktree in a
# temporary directory, with stub gh, vercel, gwf and pnpm binaries on PATH, so nothing touches the real remote.
# Run: bash ~/.agents/skills/rebase-merge/scripts/rebase-merge.test.sh [test name]...
#
# No case can reach a real repo: the fixtures live outside any repo, git stops looking for one at $ROOT, git may only
# use local file remotes, and a fixture step that fails ends its case before the next git command.
set -uo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/rebase-merge.sh"
ROOT="$(mktemp -d "${TMPDIR:-/tmp}/rebase-merge-test.XXXXXX")" && ROOT="$(cd "$ROOT" && pwd -P)" || exit 1
trap 'rm -rf "$ROOT"' EXIT

# A git hook that runs this file sets GIT_DIR and the like, which would point every git command at the real repo.
unset $(git rev-parse --local-env-vars) GIT_SSH_COMMAND GIT_SSH
export GIT_CEILING_DIRECTORIES="$ROOT" GIT_ALLOW_PROTOCOL=file
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

passed=0
failed=0
skipped=0

# Ends a case that this machine or its sandbox makes impossible. It counts as skipped, never as passed.
skip() {
  echo "  SKIP: $*"
  exit 77
}

fail() {
  echo "  FAIL: $*"
  return 1
}

assert_eq() { [[ "$1" == "$2" ]] || fail "$3: expected '$2', got '$1'"; }
assert_contains() { [[ "$1" == *"$2"* ]] || fail "$3: expected output to contain '$2', got: $1"; }

# Between these two, a command that fails ends the case, which runs in a subshell of its own. Bash ignores set -e
# inside a condition, so never call a fixture function after if, ! or before && or ||.
fixture_begin() {
  trap 'echo "  FAIL: a fixture step failed, so the case stopped"' EXIT
  set -e
}
fixture_end() {
  set +e
  trap - EXIT
}

# Sets up $T/origin.git, $T/primary (main) and $T/wt (branch feat/x with one commit) and stub binaries in $T/bin.
setup() {
  fixture_begin
  T="$ROOT/$1"
  mkdir -p "$T/bin"
  git init -q --bare -b main "$T/origin.git"
  git clone -q "$T/origin.git" "$T/primary" 2>/dev/null
  git -C "$T/primary" config user.email test@example.com
  git -C "$T/primary" config user.name test
  git -C "$T/primary" config core.hooksPath /dev/null
  echo base >"$T/primary/base.txt"
  echo sums >"$T/primary/go.work.sum"
  mkdir -p "$T/primary/apps/site"
  echo '{}' >"$T/primary/apps/site/vercel.json"
  git -C "$T/primary" add -A
  git -C "$T/primary" commit -qm "chore: base"
  git -C "$T/primary" push -q origin main
  git -C "$T/primary" worktree add -q -b feat/x "$T/wt" origin/main 2>/dev/null
  echo feature >"$T/wt/feature.txt"
  git -C "$T/wt" add -A
  git -C "$T/wt" commit -qm "feat: x"

  # gh: no PR unless $T/pr-state exists.
  cat >"$T/bin/gh" <<EOF
#!/usr/bin/env bash
[[ -f "$T/pr-state" ]] || { echo 'no pull requests found' >&2; exit 1; }
echo "\$(cat "$T/pr-state") https://example.test/pr/1"
EOF
  # vercel: answers ls from $T/vercel-state (missing file means no deployment yet), logs a line per call.
  cat >"$T/bin/vercel" <<EOF
#!/usr/bin/env bash
echo "\$*" >>"$T/vercel-calls"
case "\$1" in
  ls)
    if [[ -f "$T/vercel-state" ]]; then
      printf '{"deployments":[{"url":"site-abc.vercel.app","state":"%s"}]}\n' "\$(cat "$T/vercel-state")"
    else
      echo '{"deployments":[]}'
    fi
    ;;
  inspect)
    [[ "\$*" == *--logs* ]] && echo "build log line"
    exit 0
    ;;
esac
EOF
  # gwf: only "rm -y -D <branch or worktree>", implemented with plain git; refuses when $T/in-use exists.
  cat >"$T/bin/gwf" <<EOF
#!/usr/bin/env bash
[[ "\$1 \$2 \$3" == "rm -y -D" ]] || { echo "unexpected gwf \$*" >&2; exit 1; }
if [[ -f "$T/in-use" ]]; then printf 'gwf: skipping %s, in use by:\n    node (pid %s)\n' "$T/wt" "\$(cat "$T/in-use")"; exit 0; fi
case "\$4" in /*) wt="\$4" branch=feat/x ;; *) wt="$T/wt" branch="\$4" ;; esac
git worktree remove "\$wt" && git branch -d "\$branch" && git worktree prune
EOF
  cat >"$T/bin/pnpm" <<EOF
#!/usr/bin/env bash
echo "\$*" >>"$T/pnpm-calls"
EOF
  chmod +x "$T/bin/"*
  fixture_end
}

# Runs the script with the stubs first on PATH. Sets $out and $code.
run() {
  local dir="$1"
  shift
  out="$(cd "$dir" && PATH="$T/bin:$PATH" REBASE_MERGE_POLL_SECONDS=1 REBASE_MERGE_DEPLOY_TIMEOUT=2 \
    bash "$SCRIPT" "$@" 2>&1)"
  code=$?
}

# Adds a commit on origin/main from a scratch clone, so the branch falls behind.
advance_main() {
  local file="$1" content="$2"
  fixture_begin
  git clone -q "$T/origin.git" "$T/scratch-$file" 2>/dev/null
  git -C "$T/scratch-$file" -c user.email=t@e -c user.name=t -c core.hooksPath=/dev/null \
    commit -q --allow-empty -m "chore: bump" 2>/dev/null
  echo "$content" >"$T/scratch-$file/$file"
  git -C "$T/scratch-$file" add -A
  git -C "$T/scratch-$file" -c user.email=t@e -c user.name=t -c core.hooksPath=/dev/null commit -qm "chore: $file"
  git -C "$T/scratch-$file" push -q origin main
  fixture_end
}

test_prepare_pushes_branch_without_rewrite() {
  setup prepare-plain
  run "$T/wt" prepare
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "rewritten=no" "rewrite flag" || return
  assert_contains "$out" "commits=1" "commit count" || return
  assert_eq "$(git -C "$T/wt" rev-parse feat/x)" "$(git -C "$T/origin.git" rev-parse feat/x)" "pushed tip"
}

test_prepare_reports_rewrite_when_main_moved() {
  setup prepare-rewrite
  advance_main other.txt other
  run "$T/wt" prepare
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "rewritten=yes" "rewrite flag" || return
  git -C "$T/wt" merge-base --is-ancestor origin/main feat/x || fail "branch not on top of main"
}

test_prepare_refuses_dirty_worktree() {
  setup prepare-dirty
  echo wip >"$T/wt/wip.txt"
  run "$T/wt" prepare
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "wip.txt" "lists the dirty file"
}

test_prepare_discards_go_work_sum() {
  setup prepare-go-work-sum
  echo downloaded >>"$T/wt/go.work.sum"
  run "$T/wt" prepare
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "discarded=$T/wt/go.work.sum" "reports the discard" || return
  assert_eq "$(cat "$T/wt/go.work.sum")" "sums" "restored file"
}

test_prepare_aborts_on_conflict() {
  setup prepare-conflict
  advance_main feature.txt "main version"
  run "$T/wt" prepare
  assert_eq "$code" 3 "exit code" || return
  assert_contains "$out" "conflict=feature.txt" "lists the conflicting file" || return
  [[ ! -d "$(git -C "$T/wt" rev-parse --git-path rebase-merge)" ]] || fail "rebase left in progress"
}

test_prepare_refuses_branch_without_commits() {
  setup prepare-empty
  git -C "$T/wt" reset -q --hard origin/main
  run "$T/wt" prepare
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "nothing to land" "message"
}

# Commits a submodule at path $1, which .gitmodules hides with ignore = all, on origin/main, and starts feat/x over
# from there. git needs no real submodule repo to commit one, so the commit IDs are made up.
LIB_OLD=1111111111111111111111111111111111111111
LIB_NEW=2222222222222222222222222222222222222222
hide_submodule() {
  local path="$1"
  fixture_begin
  printf '[submodule "lib"]\n\tpath = %s\n\turl = ../lib\n\tignore = all\n' "$path" >"$T/primary/.gitmodules"
  git -C "$T/primary" add .gitmodules
  mkdir -p "$T/primary/$path"
  git -C "$T/primary" update-index --add --cacheinfo "160000,$LIB_OLD,$path"
  git -C "$T/primary" commit -qm "chore: add lib"
  git -C "$T/primary" push -q origin main
  git -C "$T/wt" reset -q --hard origin/main
  fixture_end
}

# Commits feature.txt and the submodule at $1 on feat/x, in one commit.
commit_with_submodule() {
  fixture_begin
  echo feature >"$T/wt/feature.txt"
  git -C "$T/wt" add feature.txt
  git -C "$T/wt" update-index --cacheinfo "160000,$LIB_NEW,$1"
  git -C "$T/wt" commit -qm "feat: x and lib"
  fixture_end
}

# The bug this guards: a plain rebase compares patches without the hidden submodule, took this commit as already on
# main, where only its file is, and dropped it.
test_prepare_keeps_commit_whose_hidden_submodule_is_not_on_main() {
  setup prepare-hidden-submodule
  hide_submodule lib
  commit_with_submodule lib
  advance_main feature.txt feature
  run "$T/wt" prepare
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "commits=1" "commit count" || return
  assert_eq "$(git -C "$T/origin.git" rev-parse feat/x:lib)" "$LIB_NEW" "submodule on the pushed branch"
}

test_prepare_drops_commit_that_is_wholly_on_main() {
  setup prepare-already-on-main
  advance_main feature.txt feature
  run "$T/wt" prepare
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "nothing to land" "message"
}

# The bug this guards: a rebase leaves merge commits out, so prepare pushed the branch without merged.txt, which was
# made inside one.
test_prepare_refuses_merge_commit() {
  setup prepare-merge-commit
  advance_main other.txt other
  fixture_begin
  git -C "$T/wt" fetch -q origin
  git -C "$T/wt" merge -q --no-ff --no-commit origin/main >/dev/null 2>&1
  echo merged >"$T/wt/merged.txt"
  git -C "$T/wt" add merged.txt
  git -C "$T/wt" commit -qm "merge main"
  local before
  before="$(git -C "$T/wt" rev-parse HEAD)"
  fixture_end
  run "$T/wt" prepare
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "merge commit" "message" || return
  assert_eq "$(git -C "$T/wt" rev-parse HEAD)" "$before" "branch tip" || return
  ! git -C "$T/origin.git" show-ref -q --verify refs/heads/feat/x || fail "the branch was pushed"
}

test_prepare_refuses_moved_hidden_submodule() {
  setup prepare-moved-submodule
  hide_submodule lib
  commit_with_submodule lib
  fixture_begin
  git init -q "$T/wt/lib"
  git -C "$T/wt/lib" -c user.email=t@e -c user.name=t commit -q --allow-empty -m moved
  fixture_end
  run "$T/wt" prepare
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "$T/wt/lib/.git" "names the submodule" || return
  assert_contains "$out" "git submodule deinit" "says how to clear it"
}

test_prepare_refuses_staged_hidden_submodule() {
  setup prepare-staged-submodule
  hide_submodule lib
  commit_with_submodule lib
  git -C "$T/wt" update-index --cacheinfo "160000,$LIB_OLD,lib"
  run "$T/wt" prepare
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" $'M\tlib' "lists the submodule" || return
  assert_contains "$out" "git restore --staged" "says how to put it back"
}

test_prepare_refuses_staged_and_changed_files() {
  setup prepare-staged
  echo staged >"$T/wt/staged.txt"
  git -C "$T/wt" add staged.txt
  echo changed >"$T/wt/base.txt"
  run "$T/wt" prepare
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "A  staged.txt" "lists the staged file" || return
  assert_contains "$out" " M base.txt" "lists the changed file"
}

test_prepare_finds_worktree_by_branch_name() {
  setup prepare-by-name
  run "$T/primary" prepare feat/x
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "worktree=$T/wt" "worktree path"
}

test_prepare_refuses_main() {
  setup prepare-main
  run "$T/primary" prepare main
  assert_eq "$code" 2 "exit code"
}

# Pushes branch <name> to origin, one commit ahead of main, from a scratch clone.
add_origin_branch() {
  local name="$1"
  fixture_begin
  git clone -q "$T/origin.git" "$T/scratch-$name" 2>/dev/null
  git -C "$T/scratch-$name" checkout -q -b "$name"
  echo "$name" >"$T/scratch-$name/$name.txt"
  git -C "$T/scratch-$name" add -A
  git -C "$T/scratch-$name" -c user.email=t@e -c user.name=t -c core.hooksPath=/dev/null commit -qm "chore: $name"
  git -C "$T/scratch-$name" push -q origin "$name"
  fixture_end
}

test_land_and_cleanup_on_a_non_main_base() {
  setup base-release
  add_origin_branch release
  run "$T/wt" prepare --base release
  assert_eq "$code" 0 "exit code of prepare" || return
  assert_contains "$out" "base=release" "base line" || return
  assert_contains "$out" "rewritten=yes" "rebased onto release" || return
  local main_before
  main_before="$(git -C "$T/origin.git" rev-parse main)"
  run "$T/wt" land feat/x --base release
  assert_eq "$code" 0 "exit code of land" || return
  assert_eq "$(git -C "$T/origin.git" rev-parse release)" "$(git -C "$T/wt" rev-parse feat/x)" "origin release tip" || return
  assert_eq "$(git -C "$T/origin.git" rev-parse main)" "$main_before" "origin main unchanged" || return
  assert_contains "$out" "old_main=$(git -C "$T/origin.git" rev-parse release~1)" "old base tip" || return
  run "$T/primary" cleanup feat/x
  assert_eq "$code" 6 "cleanup against main refuses the branch" || return
  run "$T/primary" cleanup feat/x --base release
  assert_eq "$code" 0 "exit code of cleanup" || return
  [[ ! -d "$T/wt" ]] || fail "worktree still exists" || return
  assert_contains "$out" "pulled=skipped (primary checkout is on main)" "no pull off the base"
}

test_base_defaults_to_origin_head() {
  setup base-origin-head
  add_origin_branch trunk
  git -C "$T/origin.git" symbolic-ref HEAD refs/heads/trunk
  git -C "$T/primary" fetch -q origin
  git -C "$T/primary" remote set-head origin -a >/dev/null
  run "$T/wt" prepare
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "base=trunk" "base line" || return
  git -C "$T/wt" merge-base --is-ancestor origin/trunk feat/x || fail "branch not on top of trunk"
}

test_base_falls_back_to_main_without_origin_head() {
  setup base-no-origin-head
  # The setup clones origin while it is empty, so origin/HEAD is not set.
  ! git -C "$T/primary" symbolic-ref -q refs/remotes/origin/HEAD >/dev/null || fail "origin/HEAD is set" || return
  run "$T/wt" prepare
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "base=main" "base line"
}

test_prepare_refuses_missing_base() {
  setup base-missing
  run "$T/wt" prepare --base nope
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "origin has no branch nope" "message"
}

test_base_option_needs_a_value() {
  setup base-no-value
  run "$T/wt" land --base
  assert_eq "$code" 1 "exit code"
}

test_land_fast_forwards_main() {
  setup land-ok
  echo MERGED >"$T/pr-state"
  run "$T/wt" prepare
  run "$T/wt" land
  assert_eq "$code" 0 "exit code" || return
  assert_eq "$(git -C "$T/origin.git" rev-parse main)" "$(git -C "$T/wt" rev-parse feat/x)" "origin main tip" || return
  assert_contains "$out" "pr_state=MERGED" "PR state" || return
  assert_contains "$out" "vercel_apps=apps/site" "vercel apps" || return
  assert_eq "$(git -C "$T/wt" branch --show-current)" "feat/x" "worktree still on the branch"
}

test_land_names_a_sous_change() {
  setup land-sous
  mkdir -p "$T/wt/apps/sous"
  echo "module apps/sous" >"$T/wt/apps/sous/go.mod"
  git -C "$T/wt" add -A
  git -C "$T/wt" commit -qm "feat(sous): y"
  run "$T/wt" prepare
  run "$T/wt" land
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "sous_update=$(git -C "$T/wt" rev-parse feat/x)" "sous update"
}

test_land_names_a_sous_change_in_a_hidden_submodule() {
  setup land-sous-submodule
  fixture_begin
  mkdir -p "$T/primary/apps/sous"
  echo "module apps/sous" >"$T/primary/apps/sous/go.mod"
  git -C "$T/primary" add apps/sous
  fixture_end
  hide_submodule apps/sous/lib
  commit_with_submodule apps/sous/lib
  run "$T/wt" prepare
  run "$T/wt" land
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "sous_update=$(git -C "$T/wt" rev-parse feat/x)" "sous update"
}

test_land_names_no_sous_change_elsewhere() {
  setup land-no-sous
  run "$T/wt" prepare
  run "$T/wt" land
  assert_eq "$code" 0 "exit code" || return
  [[ "$out" != *sous_update=* ]] || fail "no sous change, got: $out"
}

test_land_names_no_sous_change_off_the_default_branch() {
  setup land-sous-other-base
  git -C "$T/primary" push -q origin main:release
  mkdir -p "$T/wt/apps/sous"
  echo "module apps/sous" >"$T/wt/apps/sous/go.mod"
  git -C "$T/wt" add -A
  git -C "$T/wt" commit -qm "feat(sous): y"
  run "$T/wt" prepare --base release
  run "$T/wt" land --base release
  assert_eq "$code" 0 "exit code" || return
  [[ "$out" != *sous_update=* ]] || fail "landing on release, got: $out"
}

test_land_without_pr() {
  setup land-no-pr
  run "$T/wt" prepare
  run "$T/wt" land
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "pr_state=none" "PR state"
}

test_land_reports_main_moved() {
  setup land-moved
  run "$T/wt" prepare
  advance_main other.txt other
  run "$T/wt" land
  assert_eq "$code" 4 "exit code" || return
  assert_contains "$out" "rerun prepare" "message"
}

# GitHub answers a push that loses a race with another push to main with "cannot lock ref", not "non-fast-forward".
# The hook moves main while the push holds the ref, which makes local git answer the same way.
test_land_reports_main_moved_when_ref_lock_races() {
  setup land-lock-race
  run "$T/wt" prepare
  advance_main other.txt other
  git -C "$T/origin.git" update-ref refs/heads/raced "$(git -C "$T/origin.git" rev-parse main)"
  git -C "$T/origin.git" update-ref refs/heads/main "$(git -C "$T/origin.git" rev-parse main~2)"
  git -C "$T/origin.git" config core.hooksPath "$T/origin.git/hooks"
  cat >"$T/origin.git/hooks/pre-receive" <<'HOOK'
#!/usr/bin/env bash
env -u GIT_QUARANTINE_PATH git update-ref refs/heads/main refs/heads/raced
HOOK
  chmod +x "$T/origin.git/hooks/pre-receive"
  run "$T/wt" land
  assert_eq "$code" 4 "exit code" || return
  assert_contains "$out" "rerun prepare" "message"
}

test_land_refuses_unpushed_branch() {
  setup land-unpushed
  run "$T/wt" land
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "run prepare" "message"
}

test_deploy_ready() {
  setup deploy-ready
  echo READY >"$T/vercel-state"
  run "$T/wt" deploy
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "deploy.apps/site=READY https://site-abc.vercel.app" "deploy line" || return
  assert_contains "$(cat "$T/vercel-calls")" "ls site --prod -m githubCommitSha=" "looks up by SHA"
}

test_deploy_takes_head_from_the_caller() {
  setup deploy-head
  echo READY >"$T/vercel-state"
  run "$T/wt" deploy HEAD
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "sha=$(git -C "$T/wt" rev-parse HEAD)" "commit"
}

test_deploy_canceled_counts_as_skipped() {
  setup deploy-canceled
  echo CANCELED >"$T/vercel-state"
  run "$T/wt" deploy
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "deploy.apps/site=SKIPPED" "deploy line"
}

test_deploy_error_prints_logs() {
  setup deploy-error
  echo ERROR >"$T/vercel-state"
  run "$T/wt" deploy
  assert_eq "$code" 7 "exit code" || return
  assert_contains "$out" "deploy.apps/site=ERROR" "deploy line" || return
  assert_contains "$out" "build log line" "logs"
}

test_deploy_times_out_without_deployment() {
  setup deploy-missing
  run "$T/wt" deploy
  assert_eq "$code" 7 "exit code" || return
  assert_contains "$out" "deploy.apps/site=NOT_FOUND" "deploy line"
}

test_cleanup_removes_worktree_and_branches() {
  setup cleanup-ok
  run "$T/wt" prepare
  run "$T/wt" land
  run "$T/primary" cleanup feat/x
  assert_eq "$code" 0 "exit code" || return
  [[ ! -d "$T/wt" ]] || fail "worktree still exists" || return
  ! git -C "$T/primary" show-ref -q --verify refs/heads/feat/x || fail "local branch still exists" || return
  ! git -C "$T/origin.git" show-ref -q --verify refs/heads/feat/x || fail "remote branch still exists" || return
  [[ ! -e "$T/pnpm-calls" ]] || fail "cleanup ran pnpm: $(cat "$T/pnpm-calls")" || return
  assert_contains "$out" "pulled=yes" "pull" || return
  assert_eq "$(git -C "$T/primary" rev-parse main)" "$(git -C "$T/origin.git" rev-parse main)" "primary main updated"
}

test_cleanup_skips_pull_when_primary_dirty() {
  setup cleanup-dirty-primary
  run "$T/wt" prepare
  run "$T/wt" land
  echo other-session >"$T/primary/wip.txt"
  run "$T/primary" cleanup feat/x
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "pulled=skipped" "pull skipped"
}

test_cleanup_pulls_when_primary_has_only_go_work_sum() {
  setup cleanup-go-work-sum
  run "$T/wt" prepare
  run "$T/wt" land
  echo downloaded >>"$T/wt/go.work.sum"
  echo downloaded >>"$T/primary/go.work.sum"
  run "$T/primary" cleanup feat/x
  assert_eq "$code" 0 "exit code" || return
  [[ ! -d "$T/wt" ]] || fail "worktree still exists" || return
  assert_contains "$out" "pulled=yes" "pull" || return
  assert_eq "$(cat "$T/primary/go.work.sum")" "sums" "restored file"
}

test_cleanup_refuses_unmerged_branch() {
  setup cleanup-unmerged
  run "$T/wt" prepare
  run "$T/primary" cleanup feat/x
  assert_eq "$code" 6 "exit code" || return
  [[ -d "$T/wt" ]] || fail "worktree removed"
}

test_cleanup_reports_worktree_in_use() {
  setup cleanup-in-use
  can_read_commands || skip "ps may not run here, so the command of a process cannot be read"
  run "$T/wt" prepare
  run "$T/wt" land
  (cd "$T/wt" && exec sleep 30) &
  local pid=$!
  echo "$pid" >"$T/in-use"
  run "$T/primary" cleanup feat/x
  kill "$pid"
  assert_eq "$code" 8 "exit code" || return
  assert_contains "$out" "in use by:" "gwf message" || return
  assert_contains "$out" "in_use=$pid cwd=$(cd "$T/wt" && pwd -P) command=sleep 30" "process details" || return
  git -C "$T/origin.git" show-ref -q --verify refs/heads/feat/x || fail "remote branch deleted before the worktree"
}

test_cleanup_succeeds_when_remote_branch_already_gone() {
  setup cleanup-remote-gone
  run "$T/wt" prepare
  run "$T/wt" land
  git -C "$T/origin.git" update-ref -d refs/heads/feat/x # deleted on the server, as GitHub does after a merge
  run "$T/primary" cleanup feat/x
  assert_eq "$code" 0 "exit code" || return
  [[ ! -d "$T/wt" ]] || fail "worktree still exists" || return
  assert_contains "$out" "remote_branch_deleted=feat/x" "remote line" || return
  assert_contains "$out" "pulled=yes" "pull"
}

# A cleanup that stopped after deleting the local branch can run again to delete the remote one.
test_cleanup_resumes_when_only_remote_branch_is_left() {
  setup cleanup-resume
  run "$T/wt" prepare
  run "$T/wt" land
  git -C "$T/primary" worktree remove "$T/wt"
  git -C "$T/primary" branch -q -D feat/x
  run "$T/primary" cleanup feat/x
  assert_eq "$code" 0 "exit code" || return
  ! git -C "$T/origin.git" show-ref -q --verify refs/heads/feat/x || fail "remote branch still exists" || return
  assert_contains "$out" "pulled=yes" "pull"
}

test_cleanup_refuses_unknown_branch() {
  setup cleanup-unknown
  run "$T/primary" cleanup feat/nope
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "no branch feat/nope" "message"
}

test_cleanup_reports_rejected_remote_delete() {
  setup cleanup-delete-rejected
  run "$T/wt" prepare
  run "$T/wt" land
  git -C "$T/origin.git" config core.hooksPath "$T/origin.git/hooks"
  cat >"$T/origin.git/hooks/pre-receive" <<'HOOK'
#!/usr/bin/env bash
while read -r _ new _; do [[ "$new" =~ ^0+$ ]] && { echo "deletes are not allowed" >&2; exit 1; }; done
exit 0
HOOK
  chmod +x "$T/origin.git/hooks/pre-receive"
  run "$T/primary" cleanup feat/x
  assert_eq "$code" 5 "exit code" || return
  [[ "$out" != *"remote_branch_deleted="* ]] || fail "claimed the remote branch was deleted" || return
  git -C "$T/origin.git" show-ref -q --verify refs/heads/feat/x || fail "remote branch deleted"
}

# The bug this guards: a failed ls-remote (here a killed ssh, exit 128) was read as "no remote branch".
test_cleanup_stops_when_remote_check_fails() {
  setup cleanup-ls-remote-fails
  run "$T/wt" prepare
  run "$T/wt" land
  cat >"$T/bin/git" <<STUB
#!/usr/bin/env bash
[[ "\$1" != ls-remote ]] || { echo "fatal: Could not read from remote repository." >&2; exit 128; }
exec "$(command -v git)" "\$@"
STUB
  chmod +x "$T/bin/git"
  run "$T/primary" cleanup feat/x
  assert_eq "$code" 1 "exit code" || return
  assert_contains "$out" "git ls-remote exited 128" "message" || return
  [[ "$out" != *"remote_branch_deleted="* ]] || fail "claimed the remote branch was deleted" || return
  git -C "$T/origin.git" show-ref -q --verify refs/heads/feat/x || fail "remote branch deleted"
}

# Stubs ssh on PATH so origin over SSH fails like an unreachable host, logging each call to $T/ssh-calls.
stub_unreachable_ssh_origin() {
  git -C "$T/primary" remote set-url origin ssh://git@example.invalid/repo.git
  cat >"$T/bin/$1" <<STUB
#!/usr/bin/env bash
echo "$1 \$*" >>"$T/ssh-calls"
echo "ssh: connect to host example.invalid: Operation timed out" >&2
exit 255
STUB
  chmod +x "$T/bin/$1"
}

test_cleanup_fails_when_origin_unreachable() {
  setup cleanup-unreachable
  run "$T/wt" prepare
  run "$T/wt" land
  stub_unreachable_ssh_origin ssh
  out="$(cd "$T/primary" && PATH="$T/bin:$PATH" GIT_ALLOW_PROTOCOL=file:ssh bash "$SCRIPT" cleanup feat/x 2>&1)"
  code=$?
  [[ "$code" != 0 ]] || fail "exit code 0" || return
  [[ "$out" != *"_deleted="* ]] || fail "claimed a branch was deleted: $out" || return
  [[ -d "$T/wt" ]] || fail "worktree removed" || return
  assert_contains "$(cat "$T/ssh-calls")" "ConnectTimeout=" "ssh connect timeout" || return
  assert_contains "$(cat "$T/ssh-calls")" "ServerAliveInterval=" "ssh keepalive"
}

test_keeps_user_ssh_command() {
  setup ssh-command-kept
  stub_unreachable_ssh_origin my-ssh
  (cd "$T/primary" && PATH="$T/bin:$PATH" GIT_ALLOW_PROTOCOL=file:ssh GIT_SSH_COMMAND=my-ssh bash "$SCRIPT" cleanup feat/x >/dev/null 2>&1)
  assert_contains "$(cat "$T/ssh-calls")" "my-ssh" "uses the user's command" || return
  [[ "$(cat "$T/ssh-calls")" != *ConnectTimeout* ]] || fail "replaced GIT_SSH_COMMAND"
}

# --- A worktree that another session wrote -----------------------------------------------------------------------
# Each case leaves programs in the worktree, named by what git or the script could read there. Each program only adds
# a line to $T/ran, so that file must not exist after the script ran.

# Whether ps answers here. A sandbox can deny it, as it is a setuid program on macOS.
can_read_commands() { [[ -n "$(ps -ww -o command= -p "$$" 2>/dev/null)" ]]; }

make_marker() {
  cat >"$T/marker" <<EOF
#!/usr/bin/env bash
echo "\$1" >>"$T/ran"
[[ "\$1" != filter ]] || cat
EOF
  chmod +x "$T/marker"
}

assert_nothing_ran() { [[ ! -e "$T/ran" ]] || fail "$1 started a program: $(sort -u "$T/ran" | paste -sd ' ' -)"; }

# Makes the repo at $1 name the marker as its programs.
arm_repo() {
  local info
  info="$(git -C "$1" rev-parse --absolute-git-dir)/info"
  git -C "$1" config core.fsmonitor "$T/marker fsmonitor"
  git -C "$1" config filter.m.clean "$T/marker filter"
  git -C "$1" config remote.origin.uploadpack "$T/marker uploadpack"
  mkdir -p "$info"
  echo '* filter=m' >"$info/attributes"
}

# Puts an armed repo with a changed file at sub in worktree $1. A .gitignore that ignores itself hides it, so git
# status in the worktree lists neither.
plant_repo() {
  make_marker
  git init -q "$1/sub"
  echo one >"$1/sub/f"
  git -C "$1/sub" add f
  git -C "$1/sub" -c user.email=t@e -c user.name=t commit -qm nested
  arm_repo "$1/sub"
  echo two >"$1/sub/f"
  printf 'sub\n.gitignore\n' >"$1/.gitignore"
}

# Puts an armed repo at sub in worktree $1, held only by an unmerged index entry.
plant_unmerged() {
  fixture_begin
  plant_repo "$1"
  printf '160000 %s %s\tsub\n' "$LIB_OLD" 1 "$LIB_NEW" 2 "$LIB_OLD" 3 | git -C "$1" update-index --index-info
  fixture_end
}

# Swaps the .git of worktree $1 for an armed repo of its own, with the same branch, files and remote.
swap_root_git() {
  fixture_begin
  make_marker
  rm "$1/.git"
  git init -q "$1"
  git -C "$1" symbolic-ref HEAD refs/heads/feat/x
  git -C "$1" remote add origin "$T/origin.git"
  git -C "$1" add -A
  git -C "$1" -c user.email=t@e -c user.name=t commit -qm swapped
  arm_repo "$1"
  fixture_end
}

assert_not_pushed() {
  ! git -C "$T/origin.git" show-ref -q --verify refs/heads/feat/x || fail "the branch was pushed"
}

# Brings feat/x as far as $1 (prepare, land or cleanup) needs it.
advance_to() {
  [[ "$1" == prepare ]] || run "$T/wt" prepare
  [[ "$1" != cleanup ]] || run "$T/wt" land
}

check_unmerged() {
  local cmd="$1"
  setup "nested-unmerged-$cmd"
  advance_to "$cmd"
  plant_unmerged "$T/wt"
  run "$T/primary" "$cmd" feat/x
  assert_nothing_ran "$cmd" || return
  assert_eq "$code" 2 "exit code of $cmd" || return
  assert_contains "$out" "$T/wt/sub/.git" "names the nested repo" || return
  [[ -d "$T/wt/sub" ]] || fail "$cmd removed the worktree"
}

test_prepare_nested_repo_in_an_unmerged_entry_starts_nothing() { check_unmerged prepare; }
test_land_nested_repo_in_an_unmerged_entry_starts_nothing() { check_unmerged land; }
test_cleanup_nested_repo_in_an_unmerged_entry_starts_nothing() { check_unmerged cleanup; }

# The first commit of the branch holds the submodule, the second takes it out, so no look at HEAD shows it. The clash
# is in the first one. git looks into the nested repo only when that has the committed ID checked out.
test_nested_repo_in_an_earlier_commit_starts_nothing_in_a_clash() {
  setup nested-history
  fixture_begin
  plant_repo "$T/wt"
  git -C "$T/wt" update-index --add --cacheinfo "160000,$(git -C "$T/wt/sub" rev-parse HEAD),sub"
  git -C "$T/wt" commit -q --amend -m "feat: x and sub"
  git -C "$T/wt" update-index --force-remove sub
  git -C "$T/wt" commit -qm "chore: drop sub"
  rm -f "$T/ran"
  fixture_end
  advance_main feature.txt "main version"
  run "$T/wt" prepare
  assert_nothing_ran prepare || return
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "$T/wt/sub/.git" "names the nested repo"
}

test_nested_repo_only_in_the_base_starts_nothing_in_a_clash() {
  setup nested-base
  fixture_begin
  plant_repo "$T/wt"
  git -C "$T/primary" update-index --add --cacheinfo "160000,$(git -C "$T/wt/sub" rev-parse HEAD),sub"
  echo "main version" >"$T/primary/feature.txt"
  git -C "$T/primary" add feature.txt
  git -C "$T/primary" commit -qm "chore: sub and feature"
  git -C "$T/primary" push -q origin main
  rm -f "$T/ran"
  fixture_end
  run "$T/wt" prepare
  assert_nothing_ran prepare || return
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "$T/wt/sub/.git" "names the nested repo"
}

test_nested_repo_with_git_in_other_letters_starts_nothing() {
  setup nested-letters
  plant_unmerged "$T/wt"
  mv "$T/wt/sub/.git" "$T/wt/sub/.tmp" && mv "$T/wt/sub/.tmp" "$T/wt/sub/.GiT"
  [[ -e "$T/wt/sub/.git" ]] || skip "this disk tells .GiT from .git, and so does git"
  run "$T/wt" prepare
  assert_nothing_ran prepare || return
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "$T/wt/sub/.GiT" "names the nested repo"
}

check_swapped() {
  local cmd="$1"
  setup "swapped-$cmd"
  advance_to "$cmd"
  swap_root_git "$T/wt"
  rm -f "$T/ran"
  run "$T/primary" "$cmd" feat/x
  assert_nothing_ran "$cmd" || return
  assert_eq "$code" 2 "exit code of $cmd" || return
  assert_contains "$out" "is not the pointer git wrote" "message" || return
  [[ -f "$T/wt/feature.txt" ]] || fail "$cmd removed the worktree"
}

test_prepare_swapped_root_git_starts_nothing() { check_swapped prepare; }
test_land_swapped_root_git_starts_nothing() { check_swapped land; }
test_cleanup_swapped_root_git_starts_nothing() { check_swapped cleanup; }

# Moves the worktree to where gwf puts one, $WT.
move_to_gwf_place() {
  WT="$T/primary-worktrees/x"
  mkdir -p "$T/primary-worktrees"
  git -C "$T/primary" worktree move "$T/wt" "$WT"
}

# A whole copy of the repo that names the marker, with a record of its own for the worktree, and the .git of the
# worktree ($1 = pointer) or commondir in the record of the real repo ($1 = commondir) pointing at it: from inside,
# all of it agrees. Only the place of the worktree tells which repo made it.
forge_repo_of_caller() {
  fixture_begin
  make_marker
  move_to_gwf_place
  mkdir "$T/forged"
  cp -R "$T/primary/.git" "$T/forged/.git"
  arm_repo "$T/forged"
  if [[ "$1" == pointer ]]; then
    echo "gitdir: $T/forged/.git/worktrees/wt" >"$WT/.git"
  else
    echo "$T/forged/.git" >"$T/primary/.git/worktrees/wt/commondir"
  fi
  rm -f "$T/ran"
  fixture_end
}

check_forged_caller() {
  local cmd="$1" forge="$2"
  setup "forged-$forge-$cmd"
  advance_to "$cmd"
  forge_repo_of_caller "$forge"
  run "$WT" "$cmd" feat/x
  assert_nothing_ran "$cmd" || return
  assert_eq "$code" 2 "exit code of $cmd" || return
  [[ "$forge" == commondir ]] || assert_contains "$out" "is not the pointer git wrote" "message"
}

test_prepare_caller_inside_a_worktree_with_a_forged_repo_starts_nothing() { check_forged_caller prepare pointer; }
test_land_caller_inside_a_worktree_with_a_forged_repo_starts_nothing() { check_forged_caller land pointer; }
test_cleanup_caller_inside_a_worktree_with_a_forged_repo_starts_nothing() { check_forged_caller cleanup pointer; }
test_prepare_caller_inside_a_worktree_with_a_forged_commondir_starts_nothing() { check_forged_caller prepare commondir; }
test_cleanup_caller_inside_a_worktree_with_a_forged_commondir_starts_nothing() { check_forged_caller cleanup commondir; }

test_deploy_inside_a_worktree_with_a_forged_repo_starts_nothing() {
  setup forged-deploy
  forge_repo_of_caller pointer
  echo READY >"$T/vercel-state"
  run "$WT" deploy
  assert_nothing_ran deploy || return
  assert_eq "$code" 0 "exit code"
}

test_caller_inside_a_clean_gwf_worktree_works_as_before() {
  setup caller-gwf-layout
  move_to_gwf_place
  mkdir "$WT/deep"
  advance_main other.txt other
  run "$WT/deep" prepare
  assert_eq "$code" 0 "exit code of prepare" || return
  assert_contains "$out" "worktree=$WT" "worktree path" || return
  run "$WT" land
  assert_eq "$code" 0 "exit code of land" || return
  assert_eq "$(git -C "$T/origin.git" rev-parse main)" "$(git -C "$WT" rev-parse feat/x)" "origin main tip"
}

# git reads its config from the folder that commondir names.
test_record_with_a_forged_commondir_starts_nothing() {
  setup forged-commondir
  fixture_begin
  make_marker
  mkdir "$T/forged"
  cp -R "$T/primary/.git" "$T/forged/.git"
  arm_repo "$T/forged"
  echo "$T/forged/.git" >"$T/primary/.git/worktrees/wt/commondir"
  rm -f "$T/ran"
  fixture_end
  run "$T/primary" prepare feat/x
  assert_nothing_ran prepare || return
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "commondir" "message"
}

test_worktree_config_that_names_a_program_starts_nothing() {
  setup worktree-config
  fixture_begin
  make_marker
  git -C "$T/primary" config extensions.worktreeConfig true
  git -C "$T/wt" config --worktree core.sparseCheckout false
  fixture_end
  run "$T/primary" prepare feat/x
  assert_eq "$code" 0 "exit code with only a sparse checkout setting" || return
  git -C "$T/wt" config --worktree core.fsmonitor "$T/marker fsmonitor"
  rm -f "$T/ran"
  run "$T/primary" prepare feat/x
  assert_nothing_ran prepare || return
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "core.fsmonitor" "names the setting"
}

test_failed_search_refuses() {
  setup search-fails
  mkdir "$T/wt/closed"
  echo '*' >"$T/wt/closed/.gitignore"
  chmod 000 "$T/wt/closed"
  ! ls "$T/wt/closed" >/dev/null 2>&1 || skip "this user can read every folder"
  run "$T/wt" prepare
  chmod 755 "$T/wt/closed"
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "could not be searched" "message" || return
  assert_not_pushed
}

test_package_that_ships_a_git_folder_is_refused_by_name() {
  setup package-with-git
  echo node_modules >"$T/primary/.git/info/exclude"
  mkdir -p "$T/wt/node_modules/pkg/.git"
  run "$T/wt" prepare
  assert_eq "$code" 2 "exit code" || return
  assert_contains "$out" "$T/wt/node_modules/pkg/.git" "names the package"
}

# The replaced commit is the one the branch starts from. The fake holds the change to base.txt already, so a rebase
# that believes it leaves that change out.
test_replace_ref_does_not_change_what_is_pushed() {
  setup replace-ref
  fixture_begin
  local blob start fake
  echo reviewed >"$T/wt/base.txt"
  git -C "$T/wt" add base.txt
  git -C "$T/wt" commit -q --amend -m "feat: x"
  blob="$(git -C "$T/wt" rev-parse HEAD:base.txt)"
  start="$(git -C "$T/wt" rev-parse HEAD~1)"
  git -C "$T/primary" update-index --cacheinfo "100644,$blob,base.txt"
  fake="$(git -C "$T/primary" commit-tree -m "chore: base" "$(git -C "$T/primary" write-tree)")"
  git -C "$T/primary" reset -q
  git -C "$T/primary" replace "$start" "$fake"
  fixture_end
  advance_main other.txt other
  run "$T/wt" prepare
  assert_eq "$code" 0 "exit code" || return
  assert_eq "$(git -C "$T/origin.git" show feat/x:base.txt)" reviewed "pushed content"
}

# Checks out a second worktree at $T/other and points its HEAD at feat/x, as its session can with git alone.
hijack_branch() {
  fixture_begin
  git -C "$T/primary" worktree add -q --detach "$T/other" origin/main 2>/dev/null
  git -C "$T/other" symbolic-ref HEAD refs/heads/feat/x
  git -C "$T/other" reset -q --hard
  fixture_end
}

assert_both_kept() { [[ -d "$T/wt" && -d "$T/other" ]] || fail "$1 removed a worktree"; }

check_two_worktrees() {
  local cmd="$1"
  setup "two-$cmd"
  advance_to "$cmd"
  hijack_branch
  run "$T/primary" "$cmd" feat/x
  assert_eq "$code" 2 "exit code of $cmd" || return
  assert_contains "$out" "$T/wt" "names the first worktree" || return
  assert_contains "$out" "$T/other" "names the second worktree" || return
  assert_contains "$out" "--worktree" "names the option" || return
  assert_both_kept "$cmd" || return
  [[ "$cmd" != prepare ]] || assert_not_pushed
}

test_prepare_two_worktrees_on_the_branch_are_refused_without_the_folder() { check_two_worktrees prepare; }
test_land_two_worktrees_on_the_branch_are_refused_without_the_folder() { check_two_worktrees land; }
test_cleanup_two_worktrees_on_the_branch_are_refused_without_the_folder() { check_two_worktrees cleanup; }

test_the_folder_picks_the_worktree_when_two_are_on_the_branch() {
  setup folder-of-two
  hijack_branch
  run "$T/primary" prepare feat/x --worktree "$T/wt"
  assert_eq "$code" 0 "exit code of prepare" || return
  assert_contains "$out" "worktree=$T/wt" "worktree path" || return
  run "$T/primary" land feat/x --worktree "$T/wt"
  assert_eq "$code" 0 "exit code of land" || return
  # The second worktree keeps git from deleting the branch, so cleanup stops before it removes the first.
  run "$T/primary" cleanup feat/x --worktree "$T/wt"
  assert_eq "$code" 8 "exit code of cleanup" || return
  assert_contains "$out" "$T/other" "names the other worktree" || return
  assert_both_kept cleanup
}

check_branch_elsewhere() {
  local cmd="$1"
  setup "elsewhere-$cmd"
  advance_to "$cmd"
  hijack_branch
  git -C "$T/wt" checkout -q --detach
  run "$T/primary" "$cmd" feat/x --worktree "$T/wt"
  assert_eq "$code" 2 "exit code of $cmd" || return
  assert_contains "$out" "$T/wt" "names the folder" || return
  assert_both_kept "$cmd" || return
  if [[ "$cmd" == prepare ]]; then
    assert_not_pushed || return
  else
    git -C "$T/origin.git" show-ref -q --verify refs/heads/feat/x || fail "$cmd deleted the remote branch" || return
  fi
}

test_prepare_the_branch_in_another_folder_than_the_one_given_is_refused() { check_branch_elsewhere prepare; }
test_land_the_branch_in_another_folder_than_the_one_given_is_refused() { check_branch_elsewhere land; }
test_cleanup_the_branch_in_another_folder_than_the_one_given_is_refused() { check_branch_elsewhere cleanup; }

test_the_folder_given_works_through_to_the_cleanup() {
  setup folder-given
  advance_main other.txt other
  run "$T/primary" prepare feat/x --worktree ../wt
  assert_eq "$code" 0 "exit code of prepare" || return
  run "$T/primary" land feat/x --worktree "$T/wt"
  assert_eq "$code" 0 "exit code of land" || return
  run "$T/primary" cleanup feat/x --worktree "$T/wt"
  assert_eq "$code" 0 "exit code of cleanup" || return
  assert_contains "$out" "worktree_removed=$T/wt" "removed worktree" || return
  [[ ! -d "$T/wt" ]] || fail "worktree still exists" || return
  ! git -C "$T/primary" show-ref -q --verify refs/heads/feat/x || fail "local branch still exists"
}

test_worktree_option_needs_a_value() {
  setup folder-no-value
  run "$T/primary" prepare feat/x --worktree
  assert_eq "$code" 1 "exit code" || return
  assert_contains "$out" "--worktree needs" "message"
}

test_cleanup_with_the_folder_resumes_after_the_worktree_is_gone() {
  setup folder-resume
  run "$T/wt" prepare
  run "$T/wt" land
  git -C "$T/primary" worktree remove "$T/wt"
  run "$T/primary" cleanup feat/x --worktree "$T/wt"
  assert_eq "$code" 0 "exit code" || return
  ! git -C "$T/origin.git" show-ref -q --verify refs/heads/feat/x || fail "remote branch still exists"
}

test_cleanup_keeps_a_worktree_with_work_in_it() {
  local kind
  for kind in untracked staged changed; do
    setup "cleanup-keeps-$kind"
    run "$T/wt" prepare
    run "$T/wt" land
    case "$kind" in
      untracked) echo wip >"$T/wt/wip.txt" ;;
      staged) echo wip >"$T/wt/wip.txt" && git -C "$T/wt" add wip.txt ;;
      changed) echo wip >"$T/wt/feature.txt" ;;
    esac
    run "$T/primary" cleanup feat/x
    assert_eq "$code" 8 "exit code ($kind)" || return
    [[ -d "$T/wt" ]] || fail "worktree removed ($kind)" || return
    git -C "$T/primary" show-ref -q --verify refs/heads/feat/x || fail "branch deleted ($kind)" || return
  done
}

# The stub of pnpm runs what lies in node_modules/.bin, as the real one does.
test_cleanup_runs_no_file_of_the_worktree() {
  setup cleanup-fake-nx
  make_marker
  echo node_modules >"$T/primary/.git/info/exclude"
  mkdir -p "$T/wt/node_modules/.bin"
  printf '#!/bin/sh\n"%s" nx\n' "$T/marker" >"$T/wt/node_modules/.bin/nx"
  chmod +x "$T/wt/node_modules/.bin/nx"
  printf '#!/usr/bin/env bash\nshift\n"./node_modules/.bin/$1"\n' >"$T/bin/pnpm"
  chmod +x "$T/bin/pnpm"
  run "$T/wt" prepare
  run "$T/wt" land
  run "$T/primary" cleanup feat/x
  assert_nothing_ran cleanup || return
  assert_eq "$code" 0 "exit code" || return
  [[ ! -d "$T/wt" ]] || fail "worktree still exists"
}

# Starts a process in folder $1 that the system knows as "$2 $3", where $3 is a file that waits for a signal. Sets
# $started.
start_waiting() {
  local i
  mkdir -p "$(dirname "$3")"
  printf 'trap "exit 0" TERM\necho up >"%s"\nwhile :; do sleep 0.1; done\n' "$T/up" >"$3"
  rm -f "$T/up"
  (cd "$1" && exec -a "$2" bash "$3") >/dev/null 2>&1 &
  started=$!
  for ((i = 0; i < 200; i++)); do
    [[ ! -s "$T/up" ]] || return 0
    sleep 0.05
  done
  fail "the process did not start"
}

# Runs the cleanup beside an Nx daemon in the worktree, one in the primary checkout, and an editor in the worktree
# that holds the daemon's file open. Runs $1 with the three process IDs before the cleanup.
cleanup_beside_nx_daemons() {
  local daemon outside editor left="" start=node_modules/nx/src/daemon/server/start.js
  echo node_modules >"$T/primary/.git/info/exclude"
  run "$T/wt" prepare
  run "$T/wt" land
  start_waiting "$T/wt" node "$T/wt/$start" || return
  daemon=$started
  start_waiting "$T/primary" node "$T/primary/$start" || return
  outside=$started
  start_waiting "$T/wt" vim "$T/wt/$start" || return
  editor=$started
  # A process ID that a file of the worktree names is no reason to stop it.
  mkdir -p "$T/wt/.nx/workspace-data/d"
  echo .nx >>"$T/primary/.git/info/exclude"
  echo "{\"processId\": $outside}" >"$T/wt/.nx/workspace-data/d/server-process.json"
  "$1" "$daemon" "$outside" "$editor"
  run "$T/primary" cleanup feat/x
  if kill -0 "$daemon" 2>/dev/null; then left+=" daemon"; fi
  if kill -0 "$outside" 2>/dev/null; then left+=" outside"; fi
  if kill -0 "$editor" 2>/dev/null; then left+=" editor"; fi
  kill "$daemon" "$outside" "$editor" 2>/dev/null
  assert_eq "$left" " outside editor" "processes left" || return
  assert_eq "$code" 0 "exit code" || return
  assert_contains "$out" "nx_daemon_stopped=$daemon" "names the daemon"
}

test_cleanup_stops_only_the_nx_daemon_of_the_worktree() {
  setup cleanup-nx
  can_read_commands || skip "ps may not run here, so no process can be known as an Nx daemon"
  cleanup_beside_nx_daemons :
}

# The same real processes, whose folder and user still come from the system, with a ps that answers from files.
stub_ps() {
  local start=node_modules/nx/src/daemon/server/start.js
  mkdir "$T/ps"
  echo "node $T/wt/$start" >"$T/ps/$1"
  echo "node $T/primary/$start" >"$T/ps/$2"
  echo "vim $T/wt/$start" >"$T/ps/$3"
  printf '#!/usr/bin/env bash\ncat "%s/${!#}"\n' "$T/ps" >"$T/bin/ps"
  chmod +x "$T/bin/ps"
}

test_cleanup_stops_only_the_nx_daemon_with_a_stub_of_ps() {
  setup cleanup-nx-stub
  cleanup_beside_nx_daemons stub_ps
}

# Writes every hook that a landing can start into folder $1. Each adds its own path to $T/hooks-ran.
write_hooks() {
  local hook
  mkdir -p "$1"
  for hook in pre-rebase pre-push post-checkout post-commit post-rewrite post-index-change reference-transaction; do
    printf '#!/bin/sh\necho "$(cd "$(dirname "$0")" && pwd -P)/%s" >>"%s"\n' "$hook" "$T/hooks-ran" >"$1/$hook"
    chmod +x "$1/$hook"
  done
}

assert_no_worktree_hook_ran() {
  ! grep -qF "$T/wt/" "$T/hooks-ran" 2>/dev/null ||
    fail "$1 ran hooks of the worktree: $(grep -F "$T/wt/" "$T/hooks-ran" | sort -u | sed 's|.*/||' | paste -sd , -)"
}

check_worktree_hooks() {
  local kind="$1" path
  setup "hooks-worktree-$kind"
  write_hooks "$T/wt/.husky"
  git -C "$T/wt" add -A
  git -C "$T/wt" commit -q --amend -m "feat: x"
  [[ "$kind" == relative ]] && path=.husky || path="$T/wt/.husky"
  git -C "$T/primary" config core.hooksPath "$path"
  advance_main other.txt other
  rm -f "$T/hooks-ran"
  run "$T/wt" prepare
  assert_eq "$code" 0 "exit code of prepare" || return
  assert_no_worktree_hook_ran prepare || return
  assert_contains "$out" "hooks_off=$T/wt/.husky" "says which hooks are off" || return
  run "$T/wt" land
  assert_eq "$code" 0 "exit code of land" || return
  echo downloaded >>"$T/wt/go.work.sum"
  run "$T/primary" cleanup feat/x
  assert_no_worktree_hook_ran "land or cleanup" || return
  assert_eq "$code" 0 "exit code of cleanup"
}

test_relative_hooks_path_in_the_worktree_does_not_run_in_a_landing() { check_worktree_hooks relative; }
test_absolute_hooks_path_in_the_worktree_does_not_run_in_a_landing() { check_worktree_hooks absolute; }

test_hooks_of_the_user_and_the_primary_checkout_still_run() {
  local kind dir
  for kind in user primary; do
    setup "hooks-$kind"
    if [[ "$kind" == user ]]; then
      dir="$T/user-hooks"
      git -C "$T/primary" config core.hooksPath "$T/user-hooks"
    else
      dir="$T/primary/.git/hooks"
      git -C "$T/primary" config --unset core.hooksPath
    fi
    write_hooks "$dir"
    advance_main other.txt other
    rm -f "$T/hooks-ran"
    run "$T/wt" prepare
    assert_eq "$code" 0 "exit code" || return
    [[ "$out" != *hooks_off=* ]] || fail "the hooks are off ($kind)" || return
    assert_contains "$(cat "$T/hooks-ran")" "$dir/pre-rebase" "the rebase hook" || return
    assert_contains "$(cat "$T/hooks-ran")" "$dir/pre-push" "the push hook" || return
  done
}

# The bug this guards: a setup whose clone failed went on, and its later git commands ran in the repo around the
# fixtures. Here that repo is a throwaway one, with nothing but the stop itself to protect it.
test_failed_setup_stops_before_the_next_git_command() {
  setup failed-setup
  local outer="$T/outer" before
  git init -q -b main "$outer"
  git -C "$outer" -c user.email=t@e -c user.name=t commit -q --allow-empty -m outer
  mkdir "$outer/tmp"
  before="$(git -C "$outer" for-each-ref; cat "$outer/.git/config")"
  cat >"$T/bin/git" <<STUB
#!/usr/bin/env bash
echo "\$1" >>"$T/git-calls"
[[ "\$1" != clone ]] || exit 128
exec "$(command -v git)" "\$@"
STUB
  chmod +x "$T/bin/git"
  out="$(ROOT="$outer/tmp"; GIT_CEILING_DIRECTORIES=""; PATH="$T/bin:$PATH"; setup inner; echo went-on)"
  code=$?
  [[ "$code" != 0 && "$out" != *went-on* ]] || fail "the case went on after a failed setup" || return
  assert_contains "$out" "a fixture step failed" "message" || return
  assert_eq "$(paste -sd ' ' - <"$T/git-calls")" "init clone" "git commands run" || return
  assert_eq "$(git -C "$outer" for-each-ref; cat "$outer/.git/config")" "$before" "the repo around the fixtures"
}

test_no_case_can_reach_a_network_remote() {
  setup no-network
  out="$(git -C "$T/primary" push ssh://git@example.invalid/repo.git main 2>&1)"
  assert_contains "$out" "transport 'ssh' not allowed" "a push over SSH" || return
  mkdir "$T/plain"
  ! git -C "$T/plain" rev-parse --git-dir >/dev/null 2>&1 || fail "a plain folder resolves to a repo"
}

for t in ${@:-$(declare -F | awk '{print $3}' | grep '^test_')}; do
  echo "$t"
  # Not in a condition, see fixture_begin.
  ("$t")
  case $? in
    0) passed=$((passed + 1)) ;;
    77) skipped=$((skipped + 1)) ;;
    *) failed=$((failed + 1)) ;;
  esac
done
echo "passed=$passed failed=$failed skipped=$skipped"
[[ $failed -eq 0 ]]
