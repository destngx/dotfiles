#!/usr/bin/env zsh
# Tests for worktree.zsh (gwf). Each case builds a bare origin, a clone with a gwf worktree and a
# second clone that lands work on main, in a temporary directory, so nothing touches a real repo: git
# stops looking for a repo at $ROOT, may only use local file remotes, and a failed setup ends its case.
# Run: zsh git/worktree.test.zsh [case]...
# Shell options stay at zsh's defaults, as in the gwf executable, since gwf is sourced into this shell.

HERE=${0:A:h}
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/gwf-test.XXXXXX") || exit 1
ROOT=${ROOT:A}
trap 'chmod -R u+rw "$ROOT"; rm -rf -- "$ROOT"' EXIT
trap 'exit 1' INT TERM HUP  # zsh skips the EXIT trap when a signal ends it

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

# Merges a newer base into the branch, with merged.txt added inside the merge commit.
merge_with_own_edit() {
  setopt local_options err_return
  commit "$T/up" other.txt other
  command git -C "$T/up" push -q origin main
  command git -C "$WT" fetch -q origin
  command git -C "$WT" merge -q --no-ff --no-commit origin/main >/dev/null 2>&1
  commit "$WT" merged.txt merged
}

# Then lands the other commits on the base as GitHub's rebase merge does, which leaves merge commits out,
# so merged.txt is all that the base lacks.
land_all_but_merge_commit() {
  setopt local_options err_return
  merge_with_own_edit
  command git -C "$T/up" fetch -q "$T/clone" feat/topic
  command git -C "$T/up" cherry-pick $(command git -C "$T/up" rev-list --reverse --no-merges main..FETCH_HEAD) >/dev/null
  command git -C "$T/up" push -q origin main
}

# Makes the worktree stale: its branch was pushed, then deleted on origin.
upstream_gone() {
  setopt local_options err_return
  command git -C "$WT" push -q -u origin feat/topic 2>/dev/null
  command git -C "$T/up" push -q origin :feat/topic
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

# Runs gwf $2... as at a terminal: fzf picks the topic worktree and leaves the output of its preview in
# $T/preview, and each y/n prompt is printed and takes the next letter of $1, or n when none is left.
interactive() {
  local answers=$1; shift
  mkdir -p -- "$T/bin"
  rm -f -- "$T/preview"
  print -rl -- '#!/usr/bin/env bash' 'line=$(grep /topic) || exit 1' \
    "IFS=\$'\\t' read -r one two three <<<\"\$line\"" \
    'for arg; do' '  [[ $arg == --preview=* ]] || continue' '  arg=${arg#--preview=}' \
    "  arg=\${arg//\\{1\\}/\"'\$one'\"}" "  arg=\${arg//\\{2\\}/\"'\$two'\"}" \
    "  sh -c \"\$arg\" >${(q)T}/preview 2>&1" 'done' 'printf "%s\n" "$line"' >"$T/bin/fzf"
  chmod +x "$T/bin/fzf"
  (
    path=("$T/bin" $path)
    _gwf_tty() { true }
    read() {
      [[ $1 == -q ]] || { builtin read "$@"; return }
      local answer=${answers[1]:-n}
      answers=${answers[2,-1]}
      print -r -- "${2#\?}$answer"
      [[ $answer == y ]]
    }
    cd -- "$T/clone" && gwf "$@"
  ) </dev/null >"$T/out" 2>&1
}

assert_says_merge_commit() {
  [[ $(<"$T/out") == *"'feat/topic' has a merge commit"*"git branch -D feat/topic"* ]] ||
    fail "expected the reason and the command to delete the branch by hand"
}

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

# git cherry leaves merge commits out, so it lists nothing here that is missing on the base.
test_branch_with_work_in_a_merge_commit_is_kept() {
  setup merge-commit || return
  land_all_but_merge_commit || return
  local rc=0; rm_branch || rc=$?
  assert_not_ok $rc "gwf rm -y -D" && assert_all_kept && assert_says_merge_commit
}

test_merge_commit_that_is_on_the_base_is_removed() {
  setup merge-landed || return
  merge_with_own_edit || return
  command git -C "$WT" push -q origin HEAD:main || return
  local rc=0; rm_branch || rc=$?
  assert_ok $rc "gwf rm -y -D" &&
    assert_no_dir "$WT" "worktree" &&
    assert_no_branch feat/topic "local branch"
}

test_gc_keeps_branch_with_work_in_a_merge_commit() {
  setup gc-merge || return
  land_all_but_merge_commit || return
  upstream_gone || return
  local rc=0; gc -y -D || rc=$?
  assert_not_ok $rc "gwf gc -y -D" && assert_all_kept && assert_says_merge_commit
}

test_gc_removes_rebased_branch() {
  setup gc-rebased || return
  land_rebased || return
  upstream_gone || return
  local rc=0; gc -y -D || rc=$?
  assert_ok $rc "gwf gc -y -D" &&
    assert_no_dir "$WT" "worktree" &&
    assert_no_branch feat/topic "local branch"
}

# Answers yes to removing the worktree and to deleting its branch; only a branch that gwf cannot take as
# merged gets one more question, answered with no.
test_interactive_delete_asks_again_for_work_in_a_merge_commit() {
  local cmd
  for cmd in rm gc; do
    setup interactive-merge-$cmd || return
    land_all_but_merge_commit || return
    upstream_gone || return
    interactive yy $cmd
    assert_no_dir "$WT" "worktree ($cmd)" &&
      assert_branch feat/topic "local branch ($cmd)" &&
      assert_says_merge_commit || return
  done
}

test_interactive_delete_removes_rebased_branch() {
  local cmd
  for cmd in rm gc; do
    setup interactive-rebased-$cmd || return
    land_rebased || return
    upstream_gone || return
    interactive yy $cmd
    assert_no_dir "$WT" "worktree ($cmd)" && assert_no_branch feat/topic "local branch ($cmd)" || return
  done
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

# --- A worktree that another session wrote ---------------------------------------------------------------
# Each case leaves programs in the worktree, named by what git reads there. Each program only adds a line to
# $T/ran, so that file must not exist after gwf ran.

make_marker() {
  print -rl -- '#!/bin/sh' "echo \"\$1\" >>${(q)T}/ran" '[ "$1" != filter ] || cat' >"$T/marker"
  chmod +x "$T/marker"
}

assert_nothing_ran() {
  [[ ! -e $T/ran ]] || fail "$1 started a program: $(sort -u "$T/ran" | paste -sd ' ' -)"
}

# Makes the repo at $1 name the marker as its programs.
arm_repo() {
  setopt local_options err_return
  local info=$(command git -C "$1" rev-parse --absolute-git-dir)/info
  command git -C "$1" config core.fsmonitor "$T/marker fsmonitor"
  command git -C "$1" config filter.m.clean "$T/marker filter"
  command git -C "$1" config remote.origin.uploadpack "$T/marker uploadpack"
  mkdir -p -- "$info"
  print '* filter=m' >"$info/attributes"
}

# Lands the branch on origin, which makes the worktree stale, and puts an armed repo at sub in it, held only
# by an unmerged index entry.
stale_with_nested_repo() {
  setopt local_options err_return
  command git -C "$WT" push -q origin HEAD:main
  make_marker
  command git init -q "$WT/sub"
  commit "$WT/sub" f one
  arm_repo "$WT/sub"
  print two >"$WT/sub/f"
  printf 'sub\n.gitignore\n' >"$WT/.gitignore"
  printf '160000 %s %s\tsub\n' $LIB_OLD 1 $LIB_NEW 2 $LIB_OLD 3 | command git -C "$WT" update-index --index-info
}

# Lands the branch on origin and swaps the .git of the worktree for an armed repo of its own.
stale_with_swapped_git() {
  setopt local_options err_return
  command git -C "$WT" push -q origin HEAD:main
  make_marker
  rm -- "$WT/.git"
  command git init -q "$WT"
  command git -C "$WT" symbolic-ref HEAD refs/heads/feat/topic
  command git -C "$WT" remote add origin "$T/origin.git"
  command git -C "$WT" add -A
  command git -C "$WT" commit -qm swapped
  arm_repo "$WT"
  rm -f -- "$T/ran"
}

check_gc() {
  local plant=$1 mode=$2
  setup gc-$plant$mode || return
  $plant || return
  gc ${mode:#list}
  assert_nothing_ran "gc $mode ($plant)" && assert_all_kept || return
  [[ $(<"$T/out") == *"no stale worktrees"* ]] || fail "gc $mode counts the worktree as clean ($plant)"
}

test_gc_list_starts_nothing_with_a_nested_repo() { check_gc stale_with_nested_repo list }
test_gc_starts_nothing_with_a_nested_repo() { check_gc stale_with_nested_repo -y }
test_gc_list_starts_nothing_with_a_swapped_git() { check_gc stale_with_swapped_git list }
test_gc_starts_nothing_with_a_swapped_git() { check_gc stale_with_swapped_git -y }

check_rm() {
  local plant=$1 rc
  setup rm-$plant || return
  $plant || return
  rc=0; rm_branch || rc=$?
  assert_nothing_ran "gwf rm -y -D ($plant)" &&
    assert_not_ok $rc "gwf rm -y -D ($plant)" &&
    assert_all_kept || return
  case $plant in
    *nested*)  [[ $(<"$T/out") == *"$WT/sub/.git"* ]] ;;
    *swapped*) [[ $(<"$T/out") == *"is not the pointer git wrote"* ]] ;;
  esac || fail "expected the reason ($plant)"
}

test_rm_keeps_a_worktree_with_a_nested_repo_and_says_why() { check_rm stale_with_nested_repo }
test_rm_keeps_a_worktree_with_a_swapped_git_and_says_why() { check_rm stale_with_swapped_git }

# The first y is for removing the worktree, and only a second one, to the question that comes with the reason,
# forces it.
check_interactive() {
  local plant=$1
  setup interactive-$plant || return
  $plant || return
  interactive y rm
  assert_nothing_ran "interactive gwf rm ($plant)" && assert_all_kept || return
  [[ $(<"$T/out") == *"Force remove"* ]] || fail "expected the question to force ($plant)"
}

test_interactive_rm_starts_nothing_with_a_nested_repo() { check_interactive stale_with_nested_repo }
test_interactive_rm_starts_nothing_with_a_swapped_git() { check_interactive stale_with_swapped_git }

test_interactive_rm_can_force_a_worktree_with_a_nested_repo() {
  setup interactive-force || return
  stale_with_nested_repo || return
  interactive yyy rm
  assert_nothing_ran "forced gwf rm" &&
    assert_no_dir "$WT" "worktree" &&
    assert_no_branch feat/topic "local branch"
}

# The stand-in for fzf runs the preview of the line it picks, as fzf does.
check_preview() {
  local plant=$1 cmd=$2
  setup preview-$cmd-$plant || return
  $plant || return
  interactive n $cmd
  [[ -s $T/preview ]] || fail "no preview ran ($cmd, $plant)" || return
  assert_nothing_ran "the preview of $cmd ($plant)"
}

test_preview_of_switch_starts_nothing_with_a_nested_repo() { check_preview stale_with_nested_repo switch }
test_preview_of_rm_starts_nothing_with_a_nested_repo() { check_preview stale_with_nested_repo rm }
test_preview_of_switch_starts_nothing_with_a_swapped_git() { check_preview stale_with_swapped_git switch }
test_preview_of_rm_starts_nothing_with_a_swapped_git() { check_preview stale_with_swapped_git rm }

test_picker_previews_show_the_changes_and_the_log() {
  local cmd
  for cmd in switch rm gc; do
    setup preview-clean-$cmd || return
    command git -C "$WT" push -q origin HEAD:main || return
    [[ $cmd == gc ]] || print wip >"$WT/wip.txt"
    interactive n $cmd
    [[ $(<"$T/preview") == *feat/topic*two.txt* ]] || fail "$cmd: expected the branch and the log" || return
    [[ $cmd == gc || $(<"$T/preview") == *wip.txt* ]] || fail "$cmd: expected the changed file" || return
  done
}

# A whole copy of the repo that names the marker, with a record of its own for the worktree, and the .git of
# the worktree, or commondir in the record of the real repo, pointing at it. Only the place of the worktree
# tells which repo made it.
check_forged_caller() {
  local forge=$1; shift
  local -a args=("$@")
  local line="$*"
  setup forged-$forge-${args[1]}$#args || return
  make_marker
  mkdir -- "$T/forged"
  cp -R -- "$T/clone/.git" "$T/forged/.git"
  arm_repo "$T/forged" || return
  if [[ $forge == pointer ]]; then
    print "gitdir: $T/forged/.git/worktrees/topic" >"$WT/.git"
  else
    print "$T/forged/.git" >"$T/clone/.git/worktrees/topic/commondir"
  fi
  rm -f -- "$T/ran"
  (cd -- "$WT" && gwf $args) </dev/null >"$T/out" 2>&1
  assert_nothing_ran "gwf $line" && assert_all_kept || return
  [[ $line != create* ]] || command git -C "$T/clone-worktrees/new" log -1 >/dev/null 2>&1 ||
    fail "expected gwf create to work on the real repo"
}

test_gc_list_inside_a_worktree_with_a_forged_repo_starts_nothing() { check_forged_caller pointer gc }
test_gc_inside_a_worktree_with_a_forged_repo_starts_nothing() { check_forged_caller pointer gc -y }
test_rm_inside_a_worktree_with_a_forged_repo_starts_nothing() { check_forged_caller pointer rm -y -D topic }
test_ls_inside_a_worktree_with_a_forged_repo_starts_nothing() { check_forged_caller pointer ls --size }
test_create_inside_a_worktree_with_a_forged_repo_starts_nothing() { check_forged_caller pointer create feat/new }
test_gc_inside_a_worktree_with_a_forged_commondir_starts_nothing() { check_forged_caller commondir gc -y }
test_create_inside_a_worktree_with_a_forged_commondir_starts_nothing() { check_forged_caller commondir create feat/new }

# git status and git worktree remove write the index, which starts a hook of the worktree when the hooks path
# is relative.
check_hooks() {
  local line="$*"
  setup hooks-${line%% *} || return
  command git -C "$WT" push -q origin HEAD:main || return
  make_marker
  mkdir -- "$WT/.husky"
  print '*' >"$WT/.husky/.gitignore"
  print -rl -- '#!/bin/sh' "${(q)T}/marker hook" >"$WT/.husky/post-index-change"
  cp -- "$WT/.husky/post-index-change" "$WT/.husky/reference-transaction"
  chmod +x "$WT"/.husky/*
  command git -C "$T/clone" config core.hooksPath .husky || return
  touch -t 203001010000 "$WT/one.txt"
  (cd -- "$T/clone" && gwf "$@") </dev/null >"$T/out" 2>&1
  assert_nothing_ran "gwf $line" || return
  [[ $1 != rm ]] || assert_no_dir "$WT" "worktree"
}

test_gc_runs_no_hook_of_the_worktree() { check_hooks gc }
test_rm_runs_no_hook_of_the_worktree() { check_hooks rm -y -D topic }

# Runs gwf $2... in the clone with hooks turned off the way sous does it, by a hooks path below a file, where git
# cannot resolve a path. The repo's own hooks path names live hooks in the clone and in the worktree.
gwf_with_hooks_off() {
  local name=$1 dir
  shift
  for dir in "$T/clone" "$WT"; do
    mkdir -p -- "$dir/.husky"
    print '*' >"$dir/.husky/.gitignore"
    print -rl -- '#!/bin/sh' "echo ran >>${(q)T}/hooks-ran" >"$dir/.husky/post-checkout"
    chmod +x "$dir/.husky/post-checkout"
    cp -- "$dir/.husky/post-checkout" "$dir/.husky/reference-transaction"
    cp -- "$dir/.husky/post-checkout" "$dir/.husky/post-index-change"
  done
  command git -C "$T/clone" config core.hooksPath .husky || return
  print x >"$T/file"
  local -x GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=$T/file/no-hooks
  (cd -- "$T/clone" && gwf "$@") </dev/null >"$T/out" 2>&1
  assert_ok $? "gwf $name" || return
  [[ ! -e $T/hooks-ran ]] || fail "gwf $name ran a hook"
}

test_create_works_with_a_hooks_path_below_a_file() {
  setup no-hooks-create || return
  gwf_with_hooks_off create create feat/new || return
  assert_dir "$T/clone-worktrees/new" "the new worktree" && assert_branch feat/new "the new branch"
}

test_rm_works_with_a_hooks_path_below_a_file() {
  setup no-hooks-rm || return
  land_rebased || return
  gwf_with_hooks_off rm rm -y -D topic || return
  assert_no_dir "$WT" "worktree" && assert_no_branch feat/topic "local branch"
}

test_gc_works_with_a_hooks_path_below_a_file() {
  setup no-hooks-gc || return
  land_rebased && upstream_gone || return
  gwf_with_hooks_off gc gc -y -D || return
  assert_no_dir "$WT" "worktree" && assert_no_branch feat/topic "local branch"
}

# Checks out a second worktree and points its HEAD at the branch, as its session can with git alone.
hijack_branch() {
  setopt local_options err_return
  OTHER=$T/clone-worktrees/other
  command git -C "$T/clone" worktree add -q --detach "$OTHER" origin/main 2>/dev/null
  command git -C "$OTHER" symbolic-ref HEAD refs/heads/feat/topic
  command git -C "$OTHER" reset -q --hard
}

test_rm_refuses_a_branch_with_two_worktrees() {
  local arg rc
  for arg in feat/topic path; do
    setup two-${arg:t} || return
    command git -C "$WT" push -q origin HEAD:main || return
    hijack_branch || return
    [[ $arg != path ]] || arg=$WT
    rc=0; (cd -- "$T/clone" && gwf rm -y -D "$arg") </dev/null >"$T/out" 2>&1 || rc=$?
    assert_not_ok $rc "gwf rm -y -D $arg" && assert_all_kept && assert_dir "$OTHER" "second worktree" || return
    [[ $(<"$T/out") == *"$OTHER"* ]] || fail "expected the second worktree in the reason" || return
  done
  # Without -D the branch stays, so the folder alone says which one goes.
  rc=0; (cd -- "$T/clone" && gwf rm -y "$WT") </dev/null >"$T/out" 2>&1 || rc=$?
  assert_ok $rc "gwf rm -y <path>" && assert_no_dir "$WT" "worktree" && assert_dir "$OTHER" "second worktree"
}

# With no origin/HEAD the base is what the main worktree has checked out, wherever gwf is called from.
test_rm_without_a_default_branch_compares_with_the_main_worktree() {
  setup no-default || return
  command git -C "$T/clone" remote set-head origin -d || return
  (cd -- "$WT" && gwf create feat/stacked HEAD) </dev/null >/dev/null 2>&1
  [[ -f $T/clone-worktrees/stacked/two.txt ]] || fail "expected gwf create to take HEAD from the caller" || return
  local rc=0; (cd -- "$T/clone-worktrees/stacked" && gwf rm -y -D topic) </dev/null >"$T/out" 2>&1 || rc=$?
  assert_not_ok $rc "gwf rm -y -D" && assert_all_kept
}

test_worktree_whose_folder_is_gone_is_removed() {
  setup folder-gone || return
  command git -C "$WT" push -q origin HEAD:main || return
  rm -rf -- "$WT"
  local rc=0; rm_branch || rc=$?
  assert_ok $rc "gwf rm -y -D" && assert_no_branch feat/topic "local branch"
}

test_detached_worktree_is_removed() {
  setup detached || return
  command git -C "$T/clone" worktree add -q --detach "$T/clone-worktrees/zz" 2>/dev/null || return
  local rc=0; (cd -- "$T/clone" && gwf rm -y -D zz) </dev/null >"$T/out" 2>&1 || rc=$?
  assert_ok $rc "gwf rm -y -D zz" && assert_no_dir "$T/clone-worktrees/zz" "worktree" && assert_all_kept
}

test_worktree_with_work_in_it_is_kept() {
  local kind rc
  for kind in untracked staged changed; do
    setup dirty-$kind || return
    command git -C "$WT" push -q origin HEAD:main || return
    case $kind in
      untracked) print wip >"$WT/wip.txt" ;;
      staged)    print wip >"$WT/wip.txt" && command git -C "$WT" add wip.txt ;;
      changed)   print wip >"$WT/one.txt" ;;
    esac
    gc
    [[ $(<"$T/out") == *"no stale worktrees"* ]] || fail "gc offers a worktree with work in it ($kind)" || return
    rc=0; rm_branch || rc=$?
    assert_not_ok $rc "gwf rm -y -D ($kind)" && assert_all_kept || return
  done
}

test_gc_keeps_worktree_with_staged_hidden_submodule() {
  setup gc-staged || return
  hide_submodule lib || return
  commit_with_lib "$WT" one.txt one $LIB_NEW || return
  command git -C "$WT" push -q origin HEAD:main || return
  command git -C "$WT" update-index --cacheinfo "160000,$LIB_OLD,lib" || return
  gc || return
  [[ $(<"$T/out") == *"no stale worktrees"* ]] || fail "gc offers a worktree with a staged submodule move"
}

# gwf is also read into the owner's shell, whose own git commands may need replace refs.
test_replace_refs_are_off_for_gwf_alone() {
  setup replace || return
  local seen
  mkdir -p -- "$T/bin"
  print -rl -- '#!/bin/sh' "echo \"\${GIT_NO_REPLACE_OBJECTS:-unset} \$*\" >>${(q)T}/git-calls" \
    "exec ${(q)commands[git]} \"\$@\"" >"$T/bin/git"
  chmod +x "$T/bin/git"
  (path=("$T/bin" $path); cd -- "$T/clone" && gwf ls && gwf rm -y -D topic; print -r -- "${GIT_NO_REPLACE_OBJECTS:-unset}" >"$T/after") \
    </dev/null >"$T/out" 2>&1
  seen=$(grep '^unset ' "$T/git-calls" | grep -v '^unset rev-parse')
  [[ -z $seen ]] || fail "a git command of gwf believes replace refs: $seen" || return
  [[ $(<"$T/after") == unset ]] || fail "the setting stays in the shell"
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

# Runs one case of this file with a git that sends the signal to it in the middle of the setup.
test_interrupt_removes_the_throwaway_folder() {
  local signal rc
  for signal in INT TERM HUP; do
    T=$ROOT/interrupt-$signal
    mkdir -p -- "$T/bin" "$T/tmp"
    print -rl -- '#!/bin/sh' "[ \"\$1\" != clone ] || { echo sent >${(q)T}/sent; kill -$signal \$PPID; exit 1; }" \
      "exec ${(q)commands[git]} \"\$@\"" >"$T/bin/git"
    chmod +x "$T/bin/git"
    rc=0
    TMPDIR=$T/tmp PATH=$T/bin:$PATH zsh "$HERE/worktree.test.zsh" fast_forward_merged_branch_is_removed \
      >"$T/out" 2>&1 || rc=$?
    [[ -f $T/sent ]] || fail "$signal was never sent" || return
    assert_not_ok $rc "the interrupted run ($signal)" || return
    [[ $(<"$T/out") != *" passed, "* ]] || fail "$signal did not stop the run" || return
    [[ -z $(ls -A -- "$T/tmp") ]] || fail "$signal left $(ls -A -- "$T/tmp")" || return
  done
}

# The named cases, or every case above in the order of the file.
cases=("$@")
(( $#cases )) || cases=(${(f)"$(sed -n 's/^test_\([a-z_]*\)() {.*/\1/p' "$HERE/worktree.test.zsh")"})
for name in $cases; do
  run $name
done

print "$passed passed, $failed failed"
(( failed == 0 ))
