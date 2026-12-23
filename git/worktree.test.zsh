#!/usr/bin/env zsh
# Tests for worktree.zsh (gwf). Each case builds a bare origin, a clone with a gwf worktree and a
# second clone that lands work on main, in a temporary directory, so nothing touches a real repo: git
# stops looking for a repo at $ROOT, may only use local file remotes, and a failed setup ends its case.
# Run: zsh git/worktree.test.zsh
# Shell options stay at zsh's defaults, as in the gwf executable, since gwf is sourced into this shell.

HERE=${0:A:h}
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/gwf-test.XXXXXX") || exit 1
ROOT=${ROOT:A}
trap 'chmod -R u+rw "$ROOT"; rm -rf -- "$ROOT"' EXIT

# A git hook that runs this file sets GIT_DIR and the like, which would point git at the real repo.
unset $(command git rev-parse --local-env-vars)
export GIT_CEILING_DIRECTORIES=$ROOT GIT_ALLOW_PROTOCOL=file

# Keep the user's git config, hooks and gwf trust file out of the tests.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 XDG_DATA_HOME=$ROOT/xdg
export GIT_TEMPLATE_DIR=$ROOT/templates
mkdir -p -- "$GIT_TEMPLATE_DIR"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
unset GWT_ROOT

source "$HERE/worktree.zsh"

passed=0
failed=0

fail() { print -r -- "  FAIL: $*"; failed=$((failed + 1)); return 1 }
assert_ok()      { (( $1 == 0 )) || fail "$2: expected exit 0, got $1" }
assert_not_ok()  { (( $1 != 0 )) || fail "$2: expected a nonzero exit" }
assert_dir()     { [[ -d $1 ]] || fail "$2: expected $1 to exist" }
assert_no_dir()  { [[ ! -e $1 ]] || fail "$2: expected $1 to be gone" }
assert_branch()  { command git -C "$T/clone" show-ref --verify --quiet "refs/heads/$1" || fail "$2: expected branch $1" }
assert_no_branch() { ! command git -C "$T/clone" show-ref --verify --quiet "refs/heads/$1" || fail "$2: expected branch $1 to be deleted" }

commit() { print -r -- "$3" >"$1/$2" && command git -C "$1" add -- "$2" && command git -C "$1" commit -qm "$2" }

# Sets up $T/origin.git, $T/clone (main) with worktree $WT on feat/topic holding two commits, and
# $T/up, a second clone that lands work on origin's main.
setup() {
  setopt local_options err_return
  T=$ROOT/$1
  WT=$T/clone-worktrees/topic
  mkdir -p -- "$T"
  command git init -q --bare -b main "$T/origin.git"
  command git clone -q "$T/origin.git" "$T/up" 2>/dev/null
  commit "$T/up" base.txt base
  command git -C "$T/up" push -q origin main
  command git clone -q "$T/origin.git" "$T/clone"
  (cd -- "$T/clone" && gwf create feat/topic) >/dev/null 2>&1
  commit "$WT" one.txt one
  commit "$WT" two.txt two
}

# Lands the branch's commits on origin's main under new commit IDs, after another commit, as a rebase
# merge does. The clone has not fetched since.
land_rebased() {
  setopt local_options err_return
  commit "$T/up" other.txt other
  command git -C "$T/up" fetch -q "$T/clone" feat/topic
  command git -C "$T/up" cherry-pick origin/main..FETCH_HEAD >/dev/null
  command git -C "$T/up" push -q origin main
}

# Puts a submodule named $1 at lib, with ignore = all, on origin's main, and starts the branch over
# from there. git needs no real submodule repo to commit one, so its commit IDs here are made up.
LIB_OLD=${(l:40::1:)} LIB_NEW=${(l:40::2:)}
hide_submodule() {
  setopt local_options err_return
  printf '[submodule "%s"]\n\tpath = lib\n\turl = ../lib\n\tignore = all\n' "$1" >"$T/up/.gitmodules"
  command git -C "$T/up" add .gitmodules
  commit_with_lib "$T/up" readme.txt readme $LIB_OLD
  command git -C "$T/up" push -q origin main
  command git -C "$T/clone" pull -q --ff-only
  command git -C "$WT" reset -q --hard origin/main
}

# Commits file $2 with content $3 and the submodule at commit $4, in one commit.
commit_with_lib() {
  setopt local_options err_return
  print -r -- "$3" >"$1/$2"
  mkdir -p -- "$1/lib"
  command git -C "$1" add -- "$2"
  command git -C "$1" update-index --add --cacheinfo "160000,$4,lib"
  command git -C "$1" commit -qm "$2 and lib"
}

# A branch commit with a file and the hidden submodule $1, whose file alone is on the base.
hidden_submodule_missing_on_base() {
  setopt local_options err_return
  hide_submodule "$1"
  commit_with_lib "$WT" one.txt one $LIB_NEW
  commit "$T/up" one.txt one
  command git -C "$T/up" push -q origin main
}

assert_all_kept() {
  assert_dir "$WT" "worktree" && assert_branch feat/topic "local branch"
}

rm_branch() { (cd -- "$T/clone" && gwf rm -y -D topic) </dev/null >"$T/out" 2>&1 }
gc() { (cd -- "$T/clone" && gwf gc "$@") </dev/null >"$T/out" 2>&1 }

run() {
  local name=$1
  print -r -- "- $name"
  local before=$failed
  if "test_$name"; then
    passed=$((passed + 1))
  else
    (( failed > before )) || fail "test_$name stopped early"
    print -r -- "    output: $(cat -- "$T/out" 2>/dev/null)"
  fi
}

test_rebase_merged_branch_is_removed() {
  setup rebased || return
  land_rebased || return
  local rc=0; rm_branch || rc=$?
  assert_ok $rc "gwf rm -y -D" &&
    assert_no_dir "$WT" "worktree" &&
    assert_no_branch feat/topic "local branch"
}

test_branch_with_unmerged_commit_is_kept() {
  setup unmerged || return
  land_rebased || return
  commit "$WT" three.txt three || return
  local rc=0; rm_branch || rc=$?
  assert_not_ok $rc "gwf rm -y -D" &&
    assert_dir "$WT" "worktree" &&
    { [[ -f $WT/three.txt ]] || fail "worktree files: expected three.txt to stay" } &&
    assert_branch feat/topic "local branch"
}

test_fast_forward_merged_branch_is_removed() {
  setup fast-forward || return
  command git -C "$WT" push -q origin HEAD:main || return
  local rc=0; rm_branch || rc=$?
  assert_ok $rc "gwf rm -y -D" &&
    assert_no_dir "$WT" "worktree" &&
    assert_no_branch feat/topic "local branch"
}

test_commit_with_hidden_submodule_missing_on_base_is_kept() {
  setup hidden || return
  hidden_submodule_missing_on_base lib || return
  local rc=0; rm_branch || rc=$?
  assert_not_ok $rc "gwf rm -y -D" && assert_all_kept
}

# git -c cuts a name at its first "=", so the setting for this one must reach git another way.
test_hidden_submodule_with_equals_sign_in_its_name_is_seen() {
  setup hidden-equals || return
  hidden_submodule_missing_on_base 'a=b.c d' || return
  local rc=0; rm_branch || rc=$?
  assert_not_ok $rc "gwf rm -y -D" && assert_all_kept
}

# git reads .gitmodules from the index when the checkout has none.
test_hidden_submodule_is_seen_without_gitmodules_in_the_checkout() {
  setup hidden-index || return
  hidden_submodule_missing_on_base lib || return
  rm -- "$T/clone/.gitmodules" || return
  local rc=0; rm_branch || rc=$?
  assert_not_ok $rc "gwf rm -y -D" && assert_all_kept
}

test_rebased_branch_with_hidden_submodule_on_base_is_removed() {
  setup hidden-landed || return
  hide_submodule lib || return
  commit_with_lib "$WT" one.txt one $LIB_NEW || return
  land_rebased || return
  local rc=0; rm_branch || rc=$?
  assert_ok $rc "gwf rm -y -D" &&
    assert_no_dir "$WT" "worktree" &&
    assert_no_branch feat/topic "local branch"
}

# The branch is wholly on the base, so only the unreadable file can keep it.
test_nothing_is_deleted_when_gitmodules_cannot_be_read() {
  local kind rc
  for kind in no-permission bad-syntax; do
    setup unreadable-$kind || return
    hide_submodule lib || return
    commit_with_lib "$WT" one.txt one $LIB_NEW || return
    land_rebased || return
    case $kind in
      no-permission) chmod 000 "$T/clone/.gitmodules" ;;
      bad-syntax)    print '[submodule "lib' >"$T/clone/.gitmodules" ;;
    esac
    rc=0; rm_branch || rc=$?
    assert_not_ok $rc "gwf rm -y -D ($kind)" && assert_all_kept || return
    [[ $(<"$T/out") == *"cannot read .gitmodules"* ]] || fail "$kind: expected the reason in the output" || return
  done
}

# Makes the branch stale (merged, with work of its own) and moves the submodule in its checkout.
stale_with_moved_submodule() {
  setopt local_options err_return
  hide_submodule lib
  commit_with_lib "$WT" one.txt one $LIB_NEW
  command git -C "$WT" push -q origin HEAD:main
  command git init -q "$WT/lib"
  command git -C "$WT/lib" commit -q --allow-empty -m moved
}

test_gc_keeps_worktree_with_moved_hidden_submodule() {
  setup gc-moved || return
  stale_with_moved_submodule || return
  gc || return
  [[ $(<"$T/out") == *"no stale worktrees"* ]] || fail "gc offers a worktree with an uncommitted submodule move"
}

test_gc_keeps_worktree_whose_status_fails() {
  setup gc-status || return
  hide_submodule lib || return
  commit_with_lib "$WT" one.txt one $LIB_NEW || return
  command git -C "$WT" push -q origin HEAD:main || return
  print '[submodule "lib' >"$WT/.gitmodules"
  gc || return
  [[ $(<"$T/out") == *"no stale worktrees"* ]] || fail "gc offers a worktree whose status git cannot tell"
}

# In a throwaway repo around the fixtures, a setup whose clone fails must not go on to other commands.
test_failed_setup_stops_its_case() {
  setup outer || return
  local out outer=$T/up
  mkdir -- "$T/bin" "$outer/tmp"
  print -rl -- '#!/bin/sh' "[ \"\$1\" != clone ] || exit 128" "exec ${(q)commands[git]} \"\$@\"" >"$T/bin/git"
  chmod +x "$T/bin/git"
  out=$(ROOT=$outer/tmp GIT_CEILING_DIRECTORIES= path=("$T/bin" $path); setup inner || exit 3; print went-on)
  (( $? == 3 )) && [[ $out != *went-on* ]] || fail "the case went on after a failed setup" || return
  [[ $(command git -C "$outer" for-each-ref --format='%(refname)' refs/heads) == refs/heads/main ]] ||
    fail "the repo around the fixtures has a new branch"
}

# Every case above, in the order of the file.
for name in ${(f)"$(sed -n 's/^test_\([a-z_]*\)() {$/\1/p' "$HERE/worktree.test.zsh")"}; do
  run $name
done

print "$passed passed, $failed failed"
(( failed == 0 ))
