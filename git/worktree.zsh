# Git worktree helpers powered by fzf.
#
#   gwf [switch|s] [query]        switch to a worktree (default; `gwf <query>` also works)
#   gwf list|ls [-s|--size]       list worktrees (* marks the current one); --size adds disk usage
#                                 and the age of the last commit
#   gwf create|c [branch] [base]  create a worktree and cd into it; with no branch, pick one with fzf
#                                 (local, remote, or type a new name). New branches start from <base>,
#                                 defaulting to origin's default branch (fetched first), then HEAD.
#   gwf remove|rm [query]         remove worktree(s) (multi-select with tab) after confirmation,
#                                 optionally deleting their branches
#   gwf remove|rm -y [-D] <worktree>...
#                                 remove the named worktrees (path, branch, or directory name) without
#                                 prompts; dirty or in-use ones are skipped. -D also deletes each branch
#                                 whose commits are all on origin's default branch, under any commit ID
#                                 (fetched first), and skips the worktree when they are not, or when a
#                                 merge commit keeps git from telling
#   gwf gc [-y] [-D] [days]       offer stale worktrees for removal: branch merged into origin's default
#                                 branch, upstream gone, or clean and idle for [days] (default 14).
#                                 Without a terminal it only lists them; -y removes them without prompts
#   gwf trust                     review and trust this repo's .gwf/setup
#
# New worktrees live in <main-worktree>-worktrees/<dir>, or $GWT_ROOT/<repo>/<dir> when set, where
# <dir> is the branch without its type prefix ("feat/app-topic" -> "app-topic").
# After creating a worktree, an executable .gwf/setup runs with the worktree as cwd (install deps,
# write local env), so agents and humans get a ready-to-use checkout. It is taken from the new worktree
# when the repo commits one, else from the main worktree, so a local, untracked script in the main
# checkout serves every worktree. It only runs once its exact content is trusted for that repo (like
# `direnv allow`).
# Worktrees that some process is using (its cwd is inside) are never removed without asking.
#
# A worktree may hold anything that another session wrote, and gwf runs with the rights of the user, so it
# starts no program from there. gc and rm -y keep a worktree that git would read more from than files
# (_gwf_check): one that holds another repo, such as a submodule or a clone, or whose .git is not the pointer
# git wrote. rm without -y shows no status for it and only asks to force.

_gwf_tty() { [[ -t 0 ]] }

# Prints the git folder of the linked worktree that holds folder $1, found by the place of that folder and
# never by its .git: gwf keeps the worktrees of <repo> in <repo>-worktrees, others lie inside the repo. The
# repo highest up wins, since a worktree can hold a made-up one of its own. Prints nothing for any other
# folder.
_gwf_git_dir_by_place() {
  local dir=$1 repo record wt found
  while [[ $dir == /?* ]]; do
    for repo in "$dir/.git" "${dir%-worktrees}/.git" "${dir%-worktrees}.git"; do
      [[ $repo == "$dir/.git" || $dir == *-worktrees ]] || continue
      for record in "$repo"/worktrees/*(N); do
        [[ -f $record/gitdir ]] || continue
        wt=${"$(<"$record/gitdir")"%/.git}
        [[ $1 != "$wt" && $1 != "$wt"/* ]] || found=$record
      done
    done
    dir=${dir%/*}
  done
  print -r -- "$found"
}

# Prints what in git folder $1 of a linked worktree is not as git made it, or nothing. git reads its config from
# the folder that commondir names and from config.worktree, and a session can write both for its own worktree.
_gwf_record_fault() {
  local keys
  if [[ "$(cat -- "$1/commondir" 2>/dev/null)" != ../.. ]]; then
    print -r -- "$1/commondir does not name the repo, which is ../.."
  elif [[ -e $1/config.worktree || -L $1/config.worktree ]]; then
    keys=$(command git config --file "$1/config.worktree" --name-only --list 2>/dev/null) ||
      { print -r -- "git cannot read $1/config.worktree"; return; }
    keys=$(print -r -- "$keys" |
      awk '$0 && !/^(core\.(bare|worktree|sparsecheckout|sparsecheckoutcone)|index\.sparse)$/')
    [[ -z $keys ]] || print -r -- "$1/config.worktree sets more than a sparse checkout: ${keys//$'\n'/, }"
  fi
}

# Sets what gwf declares: $_gwf_dir, the git folder of the caller's checkout, $_gwf_common, the one of the repo,
# and $_gwf_home, the main worktree. The caller's folder can be a worktree that another session wrote, so its
# .git is read only when its place does not tell the repo.
_gwf_enter() {
  _gwf_dir=$(_gwf_git_dir_by_place "${PWD:A}")
  if [[ -n $_gwf_dir ]]; then
    _gwf_common=${_gwf_dir%/worktrees/*}
    [[ -z $(_gwf_record_fault "$_gwf_dir") ]] || _gwf_dir=$_gwf_common
  else
    _gwf_dir=$(command git rev-parse --absolute-git-dir 2>/dev/null) || return
    _gwf_common=$(command git rev-parse --path-format=absolute --git-common-dir) || return
  fi
  _gwf_home=$(_gwf_main)
}

# git for the caller's checkout, started in the main worktree, so a relative hooks path means a folder there.
# A replace ref makes git read other content than a commit holds, and any session of the repo can write one;
# the variable is set here alone, as this file is also read into the user's shell.
_gwf_git() {
  GIT_NO_REPLACE_OBJECTS=1 command git ${_gwf_home:+-C} ${_gwf_home:+"$_gwf_home"} \
    ${_gwf_dir:+"--git-dir=$_gwf_dir"} "$@"
}

# git for the main worktree, so that HEAD and the index are the ones there.
_gwf_main_git() { GIT_NO_REPLACE_OBJECTS=1 command git -C "$_gwf_home" "$@" }

# git for reading worktree $2, whose git folder is $1. It reads no .git there, runs no hook and no program that
# watches files, and with --ignore-submodules=all it looks into no submodule.
_gwf_wt_git() {
  local record=$1 wt=$2
  shift 2
  GIT_NO_REPLACE_OBJECTS=1 command git -C "$wt" "--git-dir=$record" "--work-tree=$wt" \
    -c submodule.recurse=false -c core.fsmonitor=false -c core.hooksPath=/dev/null "$@"
}

# The same for the previews of fzf, which run in a shell without these functions: {1} is the worktree and {2}
# its git folder, or - when _gwf_record refused it.
_gwf_preview='if [ {2} = - ]; then echo "gwf: no preview, the .git here is not the one git wrote"; else
  GIT_NO_REPLACE_OBJECTS=1; export GIT_NO_REPLACE_OBJECTS
  git -C {1} --git-dir={2} --work-tree={1} -c submodule.recurse=false -c core.fsmonitor=false -c core.hooksPath=/dev/null -c color.status=always status -sb --ignore-submodules=all
  echo; git -C {1} --git-dir={2} --work-tree={1} log --oneline --graph --color=always -30; fi'

# Sets $REPLY to the git folder of worktree $1. Fails with the reason in $why, which the caller declares, when
# the .git there is not the pointer git wrote or the folder it names is not as git made it.
_gwf_record() {
  local wt=$1 pointer name
  if [[ $wt == "$_gwf_home" ]]; then
    REPLY=$_gwf_common
    return
  fi
  [[ -f $wt/.git && ! -L $wt/.git ]] && pointer=$(<"$wt/.git")
  name=${pointer##*/}
  REPLY=$_gwf_common/worktrees/$name
  if [[ -z $name || $name == .* || $pointer != "gitdir: $REPLY" || ! -d $REPLY || -L $REPLY ||
        "$(cat -- "$REPLY/gitdir" 2>/dev/null)" != "$wt/.git" ]]; then
    why="its .git is not the pointer git wrote, a file with the absolute path of its folder in $_gwf_common/worktrees"
    return 1
  fi
  why=$(_gwf_record_fault "$REPLY")
  [[ -z $why ]]
}

# Like _gwf_record, and also fails when worktree $1 holds another repo, whose config names programs that git
# would start, or cannot be searched for one. A worktree whose folder is gone passes. Keep in step with guard_worktree in
# agents/skills/rebase-merge/scripts/rebase-merge.sh.
_gwf_check() {
  local nested
  [[ -e $1 || -L $1 ]] || return 0
  _gwf_record "$1" || return
  nested=$(command find "$1" -mindepth 2 -iname .git -print -quit 2>/dev/null) ||
    { why="it could not be searched for other repos"; return 1; }
  [[ -z $nested ]] ||
    { why="it holds another repo, $nested (move a clone away, or run git submodule deinit for a submodule)"; return 1; }
}

# The uncommitted changes of worktree $2, whose git folder is $1, after _gwf_check. The option that keeps
# status out of submodules hides a staged one too, so git diff lists that; it compares no files.
_gwf_changes() {
  local out
  out=$(_gwf_wt_git "$1" "$2" status --porcelain --ignore-submodules=all) || return
  [[ -n $out ]] || out=$(_gwf_wt_git "$1" "$2" diff --cached --name-status --ignore-submodules=none) || return
  print -rn -- "$out"
}

_gwf_require() {
  _gwf_enter || { print -u2 "gwf: not inside a git repository"; return 1; }
  ! _gwf_tty || (( $+commands[fzf] )) || { print -u2 "gwf: fzf is not installed"; return 1; }
}

# One "path<TAB>branch<TAB>sha" line per worktree; the main worktree comes first.
_gwf_rows() {
  _gwf_git worktree list --porcelain | awk '
    /^worktree / { wt = substr($0, 10); branch = ""; sha = "" }
    /^HEAD /     { sha = $2 }
    /^branch /   { branch = substr($2, 12) }
    /^detached$/ { branch = "(detached)" }
    /^bare$/     { branch = "(bare)" }
    /^$/         { if (wt != "") print wt "\t" branch "\t" sha; wt = "" }
    END          { if (wt != "") print wt "\t" branch "\t" sha }
  '
}

_gwf_main() { _gwf_rows | head -n1 | cut -f1 }

_gwf_default_base() {
  _gwf_git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || print HEAD
}

# Refresh origin so new branches and staleness checks see its current state; offline is not an error.
_gwf_fetch() {
  _gwf_git remote get-url origin >/dev/null 2>&1 || return 0
  GIT_TERMINAL_PROMPT=0 _gwf_git fetch --quiet --prune --no-recurse-submodules origin 2>/dev/null ||
    print -u2 "gwf: could not fetch origin, using local refs"
}

# The worktree that holds the caller's folder, or nothing. One can lie in another, so the longest path wins.
_gwf_top() {
  _gwf_rows | awk -F'\t' -v pwd="${PWD:A}" '
    (pwd == $1 || index(pwd, $1 "/") == 1) && length($1) > length(top) { top = $1 }
    END { if (top != "") print top }'
}

# Rows as "path<TAB>git folder<TAB>colored display line", so fzf can show field 3, preview with the first two
# and return field 1. The git folder is - when _gwf_record refuses the worktree.
_gwf_display() {
  local wt branch sha why REPLY
  _gwf_rows | while IFS=$'\t' read -r wt branch sha; do
    _gwf_record "$wt" || REPLY=-
    print -r -- "$wt"$'\t'"$REPLY"$'\t'"$branch"$'\t'"$sha"
  done | awk -F'\t' -v top="$(_gwf_top)" -v home="$HOME" '
    {
      shown = $1
      if (index(shown, home) == 1) shown = "~" substr(shown, length(home) + 1)
      mark = ($1 == top) ? "\033[1;35m*\033[0m" : " "
      printf "%s\t%s\t%s \033[32m%-32s\033[0m \033[33m%s\033[0m  \033[2m%s\033[0m\n", $1, $2, mark, $3, substr($4, 1, 7), shown
    }'
}

_gwf_pick() {
  _gwf_display | fzf --ansi --reverse --height=50% --delimiter='\t' --with-nth=3 --exit-0 \
    --preview="$_gwf_preview" \
    --preview-window='right,55%' "$@" | cut -f1
}

# Worktree paths named by each argument (path, branch, or directory name); fails on any unknown one, and on a
# name that fits more than one: a session can point the HEAD of its own worktree at any branch.
_gwf_resolve() {
  local arg wt
  for arg; do
    wt=$(_gwf_rows | awk -F'\t' -v a="$arg" -v p="${arg:A}" '
      { n = split($1, parts, "/") }
      $1 == p { path = $1 }
      $2 == a || parts[n] == a { found = found (found == "" ? "" : "\n") $1 }
      END { print (path == "" ? found : path) }')
    [[ -n $wt ]] || { print -u2 "gwf: no worktree matches '$arg'"; return 1; }
    [[ $wt != *$'\n'* ]] || { print -u2 "gwf: '$arg' fits more than one worktree, name one by its path:\n$wt"; return 1; }
    print -r -- "$wt"
  done
}

# "pid<TAB>command<TAB>cwd" for every process except this shell. Runs from / so the lookup itself
# does not count as using a worktree.
_gwf_cwds() {
  (
    cd / || return
    if (( $+commands[lsof] )); then
      lsof -w -d cwd -F pcn 2>/dev/null | awk '
        /^p/ { pid = substr($0, 2) }
        /^c/ { cmd = substr($0, 2) }
        /^n/ { print pid "\t" cmd "\t" substr($0, 2) }'
    elif [[ -d /proc ]]; then
      local p cwd
      for p in /proc/<->(N); do
        cwd=$(readlink -- $p/cwd 2>/dev/null) || continue
        print -r -- "${p:t}"$'\t'"$(<$p/comm)"$'\t'"$cwd"
      done 2>/dev/null
    fi
  ) | awk -F'\t' -v self=$$ '$1 != self'
}

# Indented "command (pid N)" lines for processes in $1 (_gwf_cwds output) whose cwd is inside $2.
_gwf_users() {
  print -r -- "$1" | awk -F'\t' -v wt="${2:A}" '
    $3 == wt || index($3, wt "/") == 1 { print "    " $2 " (pid " $1 ")" }'
}

_gwf_list() {
  if [[ $1 != (-s|--size) ]]; then
    _gwf_display | cut -f3-
    return
  fi
  # du counts APFS clones (pnpm's default import on macOS) at full size, so shared node_modules
  # look bigger than they really are.
  local wt record line size age
  _gwf_display | while IFS=$'\t' read -r wt record line; do
    size=$(du -sh -- "$wt" 2>/dev/null | cut -f1)
    age=
    [[ $record == - ]] || age=$(_gwf_git --git-dir="$record" log -1 --format=%cr 2>/dev/null)
    printf '%s \033[36m%6s\033[0m  \033[2m%s\033[0m\n' "$line" "$size" "$age"
  done
}

_gwf_switch() {
  _gwf_tty || { print -u2 "gwf: switch needs a terminal; use 'gwf list'"; return 1; }
  local dest
  dest=$(_gwf_pick --prompt='worktree> ' --query="$*" --select-1)
  [[ -n $dest ]] && cd -- "$dest"
}

_gwf_trust_file() { print -r -- "${XDG_DATA_HOME:-$HOME/.local/share}/gwf/trusted" }

# Trust entries are "<blob hash of .gwf/setup> <main worktree path>".
_gwf_trusted() {
  local setup=$1 main=$2 file=$(_gwf_trust_file) hash
  hash=$(_gwf_git hash-object --no-filters -- "$setup") || return
  [[ -f $file ]] && grep -qxF -- "$hash $main" "$file"
}

# Show the setup script and record its content as trusted for this repo, replacing older entries.
_gwf_trust_setup() {
  local setup=$1 main=$2 file=$(_gwf_trust_file) hash
  _gwf_tty || { print -u2 "gwf: trusting .gwf/setup needs a terminal"; return 1; }
  print "----- ${setup/#$HOME/~} -----"
  command cat -- "$setup"
  print "-----"
  read -q "?Trust this .gwf/setup for ${main/#$HOME/~}? It runs after every 'gwf create'. [y/N] " ||
    { print; return 1; }
  print
  hash=$(_gwf_git hash-object --no-filters -- "$setup") || return
  mkdir -p -- "${file:h}" || return
  {
    [[ -f $file ]] && awk -v m="$main" 'substr($0, index($0, " ") + 1) != m' "$file"
    print -r -- "$hash $main"
  } >"$file.tmp" && mv -- "$file.tmp" "$file"
}

# The .gwf/setup for worktree $1: its own (committed) one, else the main worktree's.
_gwf_setup_path() {
  local wt=$1 main=$2
  if [[ -e $wt/.gwf/setup ]]; then
    print -r -- "$wt/.gwf/setup"
  elif [[ -e $main/.gwf/setup ]]; then
    print -r -- "$main/.gwf/setup"
  else
    return 1
  fi
}

_gwf_trust() {
  local top=$(_gwf_top) main=$_gwf_home setup
  setup=$(_gwf_setup_path "${top:-$main}" "$main") || { print -u2 "gwf: no .gwf/setup in ${top:-$main} or $main"; return 1; }
  _gwf_trusted "$setup" "$main" && { print "gwf: ${setup/#$HOME/~} is already trusted"; return; }
  _gwf_trust_setup "$setup" "$main"
}

# Run .gwf/setup (cwd = the new worktree) if its content is trusted, offering to trust it when a
# terminal is available.
_gwf_run_setup() {
  local main=$1 setup
  setup=$(_gwf_setup_path "$PWD" "$main") && [[ -x $setup ]] || return 0
  if ! _gwf_trusted "$setup" "$main"; then
    if ! _gwf_tty; then
      print -u2 "gwf: skipped untrusted .gwf/setup; a human must review it with 'gwf trust'"
      return
    fi
    _gwf_trust_setup "$setup" "$main" || { print "gwf: skipped .gwf/setup"; return; }
  fi
  print "gwf: running ${setup/#$HOME/~}"
  "$setup" || print -u2 "gwf: .gwf/setup failed (exit $?); the worktree is still usable"
}

_gwf_create() {
  local branch=$1 base=$2 sel main root dest existing

  # Picking or creating a branch needs origin's current branches; reusing a local one does not.
  if [[ -z $branch ]] || ! _gwf_git show-ref --verify --quiet "refs/heads/$branch"; then
    _gwf_fetch
  fi

  if [[ -z $branch ]]; then
    _gwf_tty || { print -u2 "gwf: no terminal to pick a branch; pass one: gwf create <branch> [base]"; return 1; }
    sel=$(_gwf_git for-each-ref --sort=-committerdate --format='%(refname)' refs/heads refs/remotes |
      awk '!/\/HEAD$/ { sub(/^refs\/(heads|remotes)\//, ""); print }' |
      fzf --reverse --height=50% --prompt='branch> ' \
        --header='enter: select (or create from query if no match) | alt-enter: create from query' \
        --bind='enter:accept-or-print-query,alt-enter:print-query' \
        --preview="GIT_NO_REPLACE_OBJECTS=1 git --git-dir=${(qq)_gwf_dir} log --oneline --graph --color=always -30 {}" --preview-window='right,55%')
    [[ -n $sel ]] || return 1
    branch=$sel
  fi

  # A picked remote ref (origin/foo) becomes a local tracking branch named foo.
  local remote_ref=""
  if ! _gwf_git show-ref --verify --quiet "refs/heads/$branch" &&
     _gwf_git show-ref --verify --quiet "refs/remotes/$branch"; then
    remote_ref=$branch
    branch=${branch#*/}
  fi

  # Already checked out somewhere? Just go there.
  existing=$(_gwf_rows | awk -F'\t' -v b="$branch" '$2 == b { print $1; exit }')
  if [[ -n $existing ]]; then
    print "gwf: '$branch' is already checked out at $existing"
    cd -- "$existing"
    return
  fi

  main=$_gwf_home
  if [[ -n $GWT_ROOT ]]; then
    root=${GWT_ROOT:a}/${${main:t}%.git}
  else
    root=${main%.git}-worktrees
  fi
  dest=${branch#*/}
  dest=$root/${dest//\//-}
  [[ -e $dest ]] && { print -u2 "gwf: $dest already exists"; return 1; }

  if _gwf_git show-ref --verify --quiet "refs/heads/$branch"; then
    _gwf_git worktree add -- "$dest" "$branch" || return
  elif [[ -n $remote_ref ]]; then
    _gwf_git worktree add --track -b "$branch" -- "$dest" "$remote_ref" || return
  else
    [[ -n $base ]] || base=$(_gwf_default_base)
    _gwf_git worktree add --no-track -b "$branch" -- "$dest" "$base" || return
  fi
  cd -- "$dest"
  _gwf_run_setup "$main"
}

_gwf_remove() {
  local -a flags targets
  while [[ $1 == -* ]]; do
    case $1 in
      -y|--yes)           flags+=(-y) ;;
      -D|--delete-branch) flags+=(-D) ;;
      *) print -u2 "gwf: unknown option $1"; return 1 ;;
    esac
    shift
  done

  if (( ${flags[(Ie)-y]} )); then
    (( $# )) || { print -u2 "gwf: name the worktrees to remove"; return 1; }
    targets=(${(f)"$(_gwf_resolve "$@")"}) || return
  else
    _gwf_tty || { print -u2 "gwf: no terminal; use: gwf remove --yes [-D] <worktree>..."; return 1; }
    targets=(${(f)"$(_gwf_pick --multi --prompt='remove> ' --query="$*" \
      --header='tab: mark multiple | main worktree cannot be removed')"})
  fi
  # Deciding whether a branch is merged needs origin's current default branch.
  (( ${flags[(Ie)-D]} || ! ${flags[(Ie)-y]} )) && (( $#targets )) && _gwf_fetch
  _gwf_remove_paths $flags -- $targets
}

# Clean worktrees (no uncommitted changes) that are done or abandoned, as "path<TAB>reason": upstream
# gone (catches squash merges), merged into origin's default branch with commits of their own, or no
# commit and not created within $1 days. A fresh branch with no commits yet also counts as "merged",
# so it only qualifies once it goes idle.
_gwf_stale() {
  local days=${1:-14} base=$(_gwf_default_base) now=$(date +%s) wt branch sha ts changes reason why REPLY
  local -a merged gone created
  merged=(${(f)"$(_gwf_git for-each-ref --merged="$base" --format='%(refname:short)' refs/heads)"})
  gone=(${(f)"$(_gwf_git for-each-ref --format='%(refname:short) %(upstream:track)' refs/heads |
    awk '$2 == "[gone]" { print $1 }')"})
  zmodload -F zsh/stat b:zstat

  _gwf_rows | while IFS=$'\t' read -r wt branch sha; do
    [[ $wt == "$_gwf_home" || ! -d $wt ]] && continue
    _gwf_record "$wt" || continue
    if (( ${gone[(Ie)$branch]} )); then
      reason="upstream gone"
    elif (( ${merged[(Ie)$branch]} )) &&
         (( $(_gwf_git reflog show --format=%H "refs/heads/$branch" -- 2>/dev/null | wc -l) > 1 )); then
      # merged and the branch moved after creation, i.e. it had real work that landed
      reason=merged
    else
      # Last sign of life: the newest commit, or the worktree's creation (git writes commondir once,
      # in add), so a fresh worktree on an old base is not idle.
      ts=$(_gwf_git log -1 --format=%ct "$sha" -- 2>/dev/null)
      created=()
      zstat -A created +mtime -- "$REPLY/commondir" 2>/dev/null
      (( ${created[1]:-0} > ${ts:-0} )) && ts=$created[1]
      [[ -n $ts ]] && (( now - ts > days * 86400 )) || continue
      reason="idle $(( (now - ts) / 86400 ))d"
    fi
    # Last, as it reads the whole folder. A worktree that fails the check, or whose status git cannot tell,
    # does not count as clean.
    _gwf_check "$wt" && changes=$(_gwf_changes "$REPLY" "$wt" 2>/dev/null) && [[ -z $changes ]] || continue
    print -r -- "$wt"$'\t'"$reason"
  done
}

_gwf_gc() {
  local days yes=0 arg cwds wt reason users
  local -a flags candidates targets
  for arg; do
    case $arg in
      -y|--yes)           yes=1; flags+=(-y) ;;
      -D|--delete-branch) flags+=(-D) ;;
      <->)                days=$arg ;;
      *) print -u2 "gwf: usage: gwf gc [-y] [-D] [days]"; return 1 ;;
    esac
  done

  _gwf_fetch
  cwds=$(_gwf_cwds)
  _gwf_stale $days | while IFS=$'\t' read -r wt reason; do
    users=$(_gwf_users "$cwds" "$wt")
    if [[ -n $users ]]; then
      print "gwf: keeping ${wt/#$HOME/~} ($reason), in use by:\n$users"
    else
      candidates+=("$wt"$'\t'"$reason")
    fi
  done
  (( $#candidates )) || { print "gwf: no stale worktrees"; return }

  if (( ! yes )) && ! _gwf_tty; then
    print "Stale worktrees (run 'gwf gc --yes' to remove):"
    for wt in $candidates; do print "  ${${wt%%$'\t'*}/#$HOME/~}  (${wt#*$'\t'})"; done
    return
  fi

  _gwf_git worktree prune
  if (( yes )); then
    targets=(${candidates%%$'\t'*})
  else
    # Show only stale worktrees with their reason, all preselected; tab deselects the ones to keep.
    targets=(${(f)"$(_gwf_display | awk -F'\t' 'NR == FNR { why[$1] = $2; next }
        $1 in why { print $0 "  \033[36m" why[$1] "\033[0m" }' <(print -rl -- $candidates) - |
      fzf --ansi --reverse --height=50% --delimiter='\t' --with-nth=3 --multi --prompt='gc> ' \
        --header='stale worktrees, all selected | tab: keep one | enter: continue' --bind='load:select-all' \
        --preview="$_gwf_preview" \
        --preview-window='right,55%' | cut -f1)"})
  fi
  _gwf_remove_paths $flags -- $targets
}

# One git option per submodule that .gitmodules in the main worktree $1 names, setting its ignore to the value of
# $_gwf_ignore. --config-env, since -c cuts a name at its first "=". Fails when git cannot read
# .gitmodules. Git reads it from the checkout, else from the index, else from HEAD.
_gwf_submodule_ignore() {
  local file=$1/.gitmodules blob keys key
  local -a from
  local -aU options
  if [[ -e $file || -L $file ]]; then
    from=(--file "$file")
  else
    for blob in :.gitmodules HEAD:.gitmodules; do
      _gwf_main_git rev-parse --verify --quiet "$blob" >/dev/null && { from=(--blob "$blob"); break; }
    done
    (( $#from )) || return 0
  fi
  keys=$(_gwf_main_git config "${from[@]}" --name-only --list 2>/dev/null) ||
    { print -u2 "gwf: git cannot read .gitmodules in $1"; return 1; }
  for key in "${(@f)keys}"; do
    [[ $key == submodule.*.* ]] && options+=("--config-env=${key%.*}.ignore=_gwf_ignore")
  done
  (( ! $#options )) || print -rl -- "${options[@]}"
}

# Whether all work on branch $1 is on $2: the branch's tip is, or each of its commits is there as the same
# patch under another commit ID (a rebase or cherry-pick merge), i.e. `git cherry` lists no '+' commit.
# Otherwise fails with the reason in $why, which the caller declares. git cherry leaves merge commits out, so
# work made inside one, such as a solved conflict, would go unnoticed: a branch with a merge commit that $2
# lacks never counts as merged. Runs in the main worktree $3, so a base of HEAD means its checkout. git
# cherry also leaves a submodule with ignore = all in .gitmodules out of the patch and has no option against
# it, so a commit whose submodule change is not on $2 would count as merged; the config options turn that off.
_gwf_merged() {
  local out options ref=refs/heads/$1
  why="'$1' has commits not on $2"
  _gwf_main_git merge-base --is-ancestor "$ref" "$2" 2>/dev/null && return
  out=$(_gwf_main_git rev-list --merges --max-count=1 "$2..$ref" 2>/dev/null) || return
  if [[ -n $out ]]; then
    why="'$1' has a merge commit that is not on $2, so git cannot tell whether all its work is there, even after a squash merge (by hand, once its worktree is gone: git branch -D ${(q)1})"
    return 1
  fi
  options=$(_gwf_submodule_ignore "$3") || return
  out=$(_gwf_ignore=none _gwf_main_git ${(f)options} cherry "$2" "$ref" 2>/dev/null) || return
  [[ $'\n'$out != *$'\n+'* ]]
}

# Remove the given worktree paths. Interactively: confirm, then offer to remove in-use or dirty
# worktrees anyway and to delete their branches. With -y: no prompts, in-use and dirty worktrees and those
# that fail _gwf_check are skipped, and -D deletes branches whose work is all on origin's default branch and
# that no other worktree is on; any other worktree is skipped, so its branch and checkout both stay.
_gwf_remove_paths() {
  local yes=0 delete_branch=0 failed=0 main=$_gwf_home base=$(_gwf_default_base) wt branch cwds users why
  local rows others checked REPLY
  while [[ $1 != -- ]]; do
    case $1 in -y) yes=1 ;; -D) delete_branch=1 ;; esac
    shift
  done
  shift
  local -a targets=("$@")
  if (( ${targets[(Ie)$main]} )); then
    print -u2 "gwf: skipping main worktree $main"
    targets=(${targets:#$main})
  fi
  (( $#targets )) || return 1
  cwds=$(_gwf_cwds)
  # From git's own list, as a worktree can hold a .git that names another branch.
  rows=$(_gwf_rows)
  local -A branches
  print -r -- "$rows" | while IFS=$'\t' read -r wt branch _; do
    branches[$wt]=${branch:#\(*\)}
  done

  if (( ! yes )); then
    print "Worktrees to remove:"
    for wt in $targets; do
      branch=${branches[$wt]}
      print "  ${branch:-(detached)}  ${wt/#$HOME/~}"
      users=$(_gwf_users "$cwds" "$wt")
      [[ -n $users ]] && print "    in use by:\n$users"
    done
    read -q "?Remove ${#targets} worktree(s)? [y/N] " || { print; return 1; }
    print
  fi

  for wt in $targets; do
    branch=${branches[$wt]}
    users=$(_gwf_users "$cwds" "$wt")
    if [[ -n $users ]]; then
      if (( yes )); then
        print -u2 "gwf: skipping $wt, in use by:\n$users"
        failed=1
        continue
      fi
      read -q "?gwf: $wt is in use. Remove anyway? [y/N] " || { print; continue; }
      print
    fi
    if (( yes && delete_branch )) && [[ -n $branch ]]; then
      others=$(print -r -- "$rows" | awk -F'\t' -v wt="$wt" -v b="$branch" '$2 == b && $1 != wt { print $1 }')
      if [[ -n $others ]]; then
        print -u2 "gwf: skipping $wt, '$branch' cannot be deleted while another worktree is on it:\n$others"
        failed=1
        continue
      fi
      if ! _gwf_merged "$branch" "$base" "$main"; then
        print -u2 "gwf: skipping $wt, $why"
        failed=1
        continue
      fi
    fi
    checked=1
    _gwf_check "$wt" || checked=0
    if (( yes && ! checked )); then
      print -u2 "gwf: skipping $wt, $why"
      failed=1
      continue
    fi
    [[ $PWD == $wt || $PWD == $wt/* ]] && cd -- "$main"

    # git runs its status in the worktree before it removes one, which can start a hook or a watcher from there.
    if (( ! checked )) ||
       ! _gwf_git -c core.hooksPath=/dev/null -c core.fsmonitor=false worktree remove -- "$wt" 2>/dev/null; then
      if (( yes )); then
        print -u2 "gwf: skipping $wt, it has uncommitted changes"
        failed=1
        continue
      fi
      if (( checked )); then
        _gwf_changes "$REPLY" "$wt"
        print
        read -q "?gwf: $wt has changes. Force remove (discards them)? [y/N] " || { print; continue; }
      else
        print "gwf: no status for $wt, $why"
        read -q "?gwf: Force remove $wt, with whatever is in it? [y/N] " || { print; continue; }
      fi
      print
      # With --force git runs no status.
      _gwf_git -c core.hooksPath=/dev/null worktree remove --force -- "$wt" || continue
    fi
    print "removed $wt"
    [[ -n $branch ]] || continue

    if (( yes )); then
      (( delete_branch )) && { _gwf_git branch -D -- "$branch" || failed=1 }
    elif read -q "?Delete branch '$branch'? [y/N] "; then
      print
      _gwf_merged "$branch" "$base" "$main" && _gwf_git branch -D -- "$branch" ||
        { read -q "?$why. Force delete? [y/N] " && _gwf_git branch -D -- "$branch"; print; }
    else
      print
    fi
  done
  _gwf_git worktree prune
  return $failed
}

gwf() {
  local cmd=${1:-switch} _gwf_dir= _gwf_common= _gwf_home=
  (( $# )) && shift
  case $cmd in
    -h|--help|help)
      print "usage: gwf [switch|s] [query]
       gwf list|ls [-s|--size]
       gwf create|c [branch] [base]
       gwf remove|rm [query]
       gwf remove|rm -y [-D] <worktree>...
       gwf gc [-y] [-D] [days]
       gwf trust"
      return ;;
  esac
  _gwf_require || return
  case $cmd in
    switch|s)  _gwf_switch "$@" ;;
    list|ls)   _gwf_list "$@" ;;
    create|c)  _gwf_create "$@" ;;
    remove|rm) _gwf_remove "$@" ;;
    gc)        _gwf_gc "$@" ;;
    trust)     _gwf_trust ;;
    *)         _gwf_switch "$cmd" "$@" ;;
  esac
}

if (( $+functions[compdef] )); then
  # Offer each worktree's branch (or directory name when detached), described by its path.
  _gwf_complete_worktrees() {
    local wt branch sha
    local -a names displays
    while IFS=$'\t' read -r wt branch sha; do
      [[ $branch == \(*\) ]] && branch=${wt:t}
      names+=("$branch")
      displays+=("$branch  -- ${wt/#$HOME/~}")
    done < <(_gwf_rows 2>/dev/null)
    (( $#names )) && compadd -J worktrees -X '%Bworktree%b' -l -d displays -a names
  }

  _gwf() {
    local -a cmds=(
      'switch:switch to a worktree'
      'list:list worktrees'
      'create:create a worktree and cd into it'
      'remove:remove worktrees'
      'gc:remove stale worktrees'
      'trust:review and trust .gwf/setup'
    )
    if (( CURRENT == 2 )); then
      _describe -t commands 'gwf command' cmds
      _gwf_complete_worktrees
    elif [[ $words[2] == (remove|rm) ]]; then
      compadd -- -y -D
      _gwf_complete_worktrees
    elif [[ $words[2] == gc ]]; then
      compadd -- -y -D
    elif (( CURRENT == 3 )) && [[ $words[2] == (switch|s) ]]; then
      _gwf_complete_worktrees
    elif [[ $words[2] == (create|c) ]]; then
      local -a branches=(${(f)"$(command git for-each-ref --format='%(refname:short)' refs/heads refs/remotes 2>/dev/null)"})
      compadd -a branches
    fi
  }
  compdef _gwf gwf
fi
