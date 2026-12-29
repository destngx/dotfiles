#!/usr/bin/env bash
# Mechanical steps of the rebase-merge skill. Each subcommand prints key=value lines on stdout, messages on stderr,
# and stops with a distinct exit code so the agent only has to make the judgement calls between steps.
#
#   prepare [branch] [--base BRANCH] [--worktree DIR]   rebase the branch's worktree onto origin/<base> and push the
#                                                       branch
#   land [branch] [--base BRANCH] [--worktree DIR]      fast-forward origin/<base> to the pushed branch and verify it
#   deploy [sha]                                        wait for the production deploy of every app with a vercel.json
#                                                       (default: the tip of origin's default branch)
#   cleanup <branch> [--base BRANCH] [--worktree DIR]   remove the merged branch's worktree, local and remote branch,
#                                                       then pull the primary checkout
#
# The worktree may hold anything that another session wrote, and this script runs with the rights of the user, so it
# starts no program from there (guard_worktree). With --worktree it works in that folder and refuses any other.
# Without it, it takes the worktree that has the branch checked out, and refuses when more than one has.
#
# The base defaults to origin's default branch (refs/remotes/origin/HEAD), or main when origin/HEAD is not set.
# prepare, land and cleanup print base=<branch> first. The keys old_main and main hold the base's old and new tips.
# land prints sous_update=<sha> when the landing changed sous on the default branch. hooks_off=<dir> says that the
# git hooks of the repo lie inside the worktree and did not run. A hooks path where no folder is holds no hooks, so
# the script goes on without any.
#
# Exit codes:
#   0 done            1 usage or unexpected error   2 precondition not met   3 rebase conflict
#   4 base moved      5 push rejected                6 verification failed    7 deploy failed or missing
#   8 cleanup refused (worktree dirty or in use)
#
# Env: REBASE_MERGE_POLL_SECONDS (default 10), REBASE_MERGE_DEPLOY_TIMEOUT (seconds per app, default 600),
# REBASE_MERGE_PR_TRIES (default 6).
set -euo pipefail

POLL_SECONDS="${REBASE_MERGE_POLL_SECONDS:-10}"
DEPLOY_TIMEOUT="${REBASE_MERGE_DEPLOY_TIMEOUT:-600}"
PR_TRIES="${REBASE_MERGE_PR_TRIES:-6}"

# A replace ref makes git read other content than a commit holds, and any session of the repo can write one.
export GIT_NO_REPLACE_OBJECTS=1

# Prints the git folder of the linked worktree that holds folder $1, found by the place of that folder and never by
# its .git: gwf keeps the worktrees of <repo> in <repo>-worktrees, others lie inside the repo. The repo highest up
# wins, since a worktree can hold a made-up one of its own. Prints nothing for any other folder.
git_dir_by_place() {
  local dir="$1" repo record wt found=""
  while [[ "$dir" == /?* ]]; do
    for repo in "$dir/.git" "${dir%-worktrees}/.git" "${dir%-worktrees}.git"; do
      [[ "$repo" == "$dir/.git" || "$dir" == *-worktrees ]] || continue
      for record in "$repo"/worktrees/*; do
        [[ -f "$record/gitdir" ]] || continue
        IFS= read -r wt <"$record/gitdir" || true
        wt="${wt%/.git}"
        [[ "$1" != "$wt" && "$1" != "$wt"/* ]] || found="$record"
      done
    done
    dir="${dir%/*}"
  done
  printf '%s' "$found"
}

# Prints what in git folder $1 of a linked worktree is not as git made it, or nothing. git reads its config from the
# folder that commondir names and from config.worktree, and a session can write both for its own worktree.
record_fault() {
  local keys
  if [[ "$(cat "$1/commondir" 2>/dev/null)" != ../.. ]]; then
    printf '%s' "$1/commondir does not name the repo, which is ../.."
  elif [[ -e "$1/config.worktree" || -L "$1/config.worktree" ]]; then
    if ! keys="$(git config --file "$1/config.worktree" --name-only --list 2>/dev/null)"; then
      printf '%s' "git cannot read $1/config.worktree"
      return
    fi
    keys="$(awk '$0 && !/^(core\.(bare|worktree|sparsecheckout|sparsecheckoutcone)|index\.sparse)$/' <<<"$keys")"
    [[ -z "$keys" ]] || printf '%s' "$1/config.worktree sets more than a sparse checkout: ${keys//$'\n'/, }"
  fi
}

# git for the repo of the caller's folder. That folder can be the worktree itself, so its .git is read only when its
# place does not tell the repo.
CALLER_GIT=(git)
caller_record="$(git_dir_by_place "$(pwd -P)")"
if [[ -n "$caller_record" ]]; then
  [[ -z "$(record_fault "$caller_record")" ]] || caller_record="${caller_record%/worktrees/*}"
  CALLER_GIT+=("--git-dir=$caller_record")
fi

# Without these, a stalled SSH connection to origin blocks a git network call for good (it once sat for 7 minutes).
# The options add to ~/.ssh/config. A command the user set themselves wins.
if [[ -z "${GIT_SSH_COMMAND:-}${GIT_SSH:-}" ]] && ! "${CALLER_GIT[@]}" config core.sshCommand >/dev/null; then
  export GIT_SSH_COMMAND="ssh -o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=4"
fi

kv() { printf '%s=%s\n' "$1" "$2"; }

die() {
  local code="$1"
  shift
  echo "rebase-merge: $*" >&2
  exit "$code"
}

primary_checkout() {
  "${CALLER_GIT[@]}" worktree list --porcelain | awk '/^worktree /{print substr($0, 10); exit}'
}

# Prints origin's default branch, or main when origin/HEAD is not set.
default_base() {
  local head
  head="$("${CALLER_GIT[@]}" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" || head=""
  if [[ "$head" == origin/?* ]]; then
    echo "${head#origin/}"
  else
    echo main
  fi
}

# True when path $1 is folder $2 or lies in it. Compares the folders themselves, as a path can be written in more
# than one way.
is_inside() {
  local dir="$1"
  while [[ "$dir" == /?* ]]; do
    [[ ! "$dir" -ef "$2" ]] || return 0
    dir="${dir%/*}"
  done
  return 1
}

# Prints where the hooks folder of the git command in the arguments lies, with every symlink followed. Fails with the
# code and the words of git when git cannot tell.
#
# git stops at a path below a file, such as /dev/null/no-hooks, which callers use to turn hooks off, sous among them.
# No folder can be there, so this prints the place of that file: a file in the worktree is one that its session can
# replace with a folder at any time.
hooks_folder() {
  local path found words code
  path="$("$@" rev-parse --git-path hooks/x)" || return
  path="${path%/x}"
  # With an empty hooks path git looks for hooks in the root folder, and cannot resolve the path either.
  [[ -n "$path" ]] || { echo /; return; }
  until found="$("$@" rev-parse --path-format=absolute --git-path hooks 2>/dev/null)"; do
    code=0
    words="$(LC_ALL=C "$@" rev-parse --path-format=absolute --git-path hooks 2>&1 >/dev/null)" || code=$?
    if [[ "$words" != *"fatal: Invalid path '"*"': Not a directory" || "$path" != */* ]]; then
      printf '%s\n' "$words" >&2
      return "$((code ? code : 1))"
    fi
    path="${path%/*}"
    set -- "$@" -c "core.hooksPath=$path"
  done
  printf '%s\n' "$found"
}

# Turns git hooks off for the git commands after this one, those of other programs too.
turn_hooks_off() {
  local n="${GIT_CONFIG_COUNT:-0}"
  export "GIT_CONFIG_KEY_$n=core.hooksPath" "GIT_CONFIG_VALUE_$n=/dev/null" "GIT_CONFIG_COUNT=$((n + 1))"
  # The settings of a git -c around this script are in this variable, and win over the ones above.
  [[ -z "${GIT_CONFIG_PARAMETERS:-}" ]] || export GIT_CONFIG_PARAMETERS="$GIT_CONFIG_PARAMETERS 'core.hooksPath=/dev/null'"
}

# Goes to the primary checkout and sets $primary to it, so that no later command runs in the caller's folder: gh,
# vercel and tool shims read their settings from where they start. Later git commands work on its repo, without the
# hooks when an absolute hooks path names a folder in a worktree.
enter_primary() {
  local hooks linked
  primary="$(primary_checkout)" || primary=""
  [[ -n "$primary" ]] || die 2 "not inside a git repository"
  cd "$primary"
  CALLER_GIT=(git)
  hooks="$(hooks_folder git)"
  while IFS= read -r linked; do
    is_inside "$hooks" "$linked" || continue
    turn_hooks_off
    kv hooks_off "$hooks"
    break
  done < <(git worktree list --porcelain | awk '/^worktree / && n++ {print substr($0, 10)}')
}

# Splits the arguments of prepare, land and cleanup into $base (from --base, else default_base), $folder (from
# --worktree, as an absolute path) and $arg (the one optional positional argument), then prints base=<branch>.
parse_args() {
  base=""
  folder=""
  arg=""
  local positional=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --base)
        [[ -n "${2:-}" && "$2" != -* ]] || die 1 "--base needs a branch name"
        base="$2"
        shift 2
        ;;
      --worktree)
        [[ -n "${2:-}" && "$2" != -* ]] || die 1 "--worktree needs the path of the worktree"
        folder="$(CDPATH="" cd -- "$2" 2>/dev/null && pwd -P)" || folder="$2"
        [[ "$folder" == /* ]] || folder="$PWD/$folder"
        shift 2
        ;;
      -*) die 1 "unknown option $1" ;;
      *)
        ((positional == 0)) || die 1 "unexpected argument $1"
        arg="$1"
        positional=1
        shift
        ;;
    esac
  done
  base="${base:-$(default_base)}"
  kv base "$base"
}

# Fails unless origin has the base branch. Call it after fetching, in the primary checkout.
require_base() {
  git rev-parse -q --verify "refs/remotes/origin/$base" >/dev/null || die 2 "origin has no branch $base"
}

# Prints the worktrees that have branch $1 checked out, one on a line. A session can point the HEAD of its own
# worktree at any branch, so there can be more than one.
worktrees_on() {
  git worktree list --porcelain |
    awk -v ref="branch refs/heads/$1" '/^worktree /{path = substr($0, 10)} $0 == ref {print path}'
}

# Sets $wt to the worktree of $branch: $folder when the caller named one, else the only one on the branch, or
# nothing when none is.
find_worktree() {
  local all
  all="$(worktrees_on "$branch")"
  if [[ -n "$folder" ]]; then
    if grep -qxF -- "$folder" <<<"$all"; then
      wt="$folder"
    elif [[ -n "$all" ]]; then
      die 2 "$branch is not checked out in $folder, but in:"$'\n'"$all"
    elif [[ -e "$folder" ]]; then
      die 2 "$branch is not checked out in $folder"
    else
      wt=""
    fi
  elif [[ "$all" == *$'\n'* ]]; then
    die 2 "more than one worktree is on $branch, so name the right one with --worktree <path>:"$'\n'"$all"
  else
    wt="$all"
  fi
}

# Resolves the branch argument (default: the caller's current branch) and its worktree into $branch and $wt, goes to
# the primary checkout and checks the worktree.
resolve_branch_worktree() {
  branch="${1:-$("${CALLER_GIT[@]}" branch --show-current)}"
  [[ -n "$branch" ]] || die 2 "no branch given and HEAD is detached"
  [[ "$branch" != "$base" ]] || die 2 "refusing to land $base onto itself; name the feature branch"
  enter_primary
  find_worktree
  [[ -n "$wt" ]] || die 2 "no worktree has $branch checked out; create one with gwf"
  [[ "$wt" != "$primary" ]] || die 2 "$branch is checked out in the primary checkout; move it to a worktree"
  guard_worktree
}

# Refuses $wt when git would read more from it than files: another session wrote it, and git starts the programs that
# the config of a repo names. Then sets WGIT, the only git command to use in $wt. It names the git folder itself, so a
# .git that is swapped later is not read, and never looks into a submodule. Keep in step with _gwf_check in
# git/worktree.zsh.
guard_worktree() {
  local common pointer name record fault nested hooks refused="refusing $wt, which another session may have written:"
  [[ -d "$wt" ]] || die 2 "the worktree $wt is gone; git worktree prune, run in $primary, forgets it"
  common="$(git rev-parse --path-format=absolute --git-common-dir)"
  pointer="$([[ ! -f "$wt/.git" || -L "$wt/.git" ]] || cat "$wt/.git")"
  name="${pointer##*/}"
  record="$common/worktrees/$name"
  [[ -n "$name" && "$name" != .* && "$pointer" == "gitdir: $record" && -d "$record" && ! -L "$record" &&
    "$(cat "$record/gitdir" 2>/dev/null)" == "$wt/.git" ]] ||
    die 2 "$refused its .git is not the pointer git wrote, a file with the absolute path of its folder in $common/worktrees"
  fault="$(record_fault "$record")"
  [[ -z "$fault" ]] || die 2 "$refused $fault"
  nested="$(find "$wt" -mindepth 2 -iname .git -print -quit)" ||
    die 2 "$refused it could not be searched for other repos"
  [[ -z "$nested" ]] ||
    die 2 "$refused it holds another repo, $nested; move a clone away, or run git submodule deinit for a submodule"

  WGIT=(git -C "$wt" "--git-dir=$record" "--work-tree=$wt" -c submodule.recurse=false -c core.fsmonitor=false)
  hooks="$(hooks_folder "${WGIT[@]}")"
  if is_inside "$hooks" "$wt"; then
    WGIT+=(-c core.hooksPath=/dev/null)
    kv hooks_off "$hooks"
  fi
}

# Go rewrites go.work.sum on its own whenever a build or test downloads a module, so a change to it is never work
# to keep. Restores it in checkout $1, with the git command in the rest of the arguments, and reports the path.
discard_go_work_sum() {
  local dir="$1"
  shift
  if ! "$@" diff --quiet --ignore-submodules=all HEAD -- go.work.sum 2>/dev/null; then
    "$@" checkout -q HEAD -- go.work.sum
    kv discarded "$dir/go.work.sum"
  fi
}

require_clean() {
  local dirty hint=""
  discard_go_work_sum "$wt" "${WGIT[@]}"
  dirty="$("${WGIT[@]}" status --porcelain --ignore-submodules=all)"
  if [[ -z "$dirty" ]]; then
    # The option that keeps status out of submodules hides a staged one too. This compares no files.
    dirty="$("${WGIT[@]}" diff --cached --name-status --ignore-submodules=none)"
    [[ -n "$dirty" ]] || return 0
    hint=$'\n'"A submodule is staged. If you did not change it, do not commit it: git restore --staged <path> puts it back."
  fi
  die 2 "uncommitted changes in $wt, commit them first:"$'\n'"$dirty$hint"
}

vercel_apps_at() {
  git ls-tree -r --name-only "$1" | awk '/(^|\/)vercel\.json$/ {sub(/\/?vercel\.json$/, ""); print}'
}

cmd_prepare() {
  parse_args "$@"
  resolve_branch_worktree "$arg"
  require_clean
  "${WGIT[@]}" fetch -q --no-recurse-submodules origin
  require_base

  local before after merges rebase_out conflicts
  before="$("${WGIT[@]}" rev-parse HEAD)"
  # A rebase leaves merge commits out, and with them any work made inside one, such as a solved conflict.
  merges="$("${WGIT[@]}" rev-list --merges --max-count=1 "origin/$base..HEAD")"
  [[ -z "$merges" ]] ||
    die 2 "$branch has a merge commit, which a rebase leaves out with any work made inside it; squash the branch to one commit first"
  # A plain rebase skips a commit whose patch is on the base, and the patch leaves out a submodule that .gitmodules
  # hides, so it would drop a submodule change that is not there. With the option git replays every commit and drops
  # only one that turns out empty.
  if ! rebase_out="$("${WGIT[@]}" rebase --reapply-cherry-picks "origin/$base" 2>&1)"; then
    # Not git diff, which looks into the submodules of the index, wherever a commit put them there.
    conflicts="$("${WGIT[@]}" ls-files -u | cut -f2- | sort -u)"
    "${WGIT[@]}" rebase --abort
    if [[ -z "$conflicts" ]]; then
      die 1 "rebase failed without conflicts, aborted:"$'\n'"$rebase_out"
    fi
    while IFS= read -r f; do kv conflict "$f"; done <<<"$conflicts"
    die 3 "rebase onto origin/$base conflicts; aborted, the branch is unchanged"
  fi
  after="$("${WGIT[@]}" rev-parse HEAD)"

  local commits
  commits="$("${WGIT[@]}" rev-list --count "origin/$base..HEAD")"
  [[ "$commits" -gt 0 ]] || die 2 "$branch has no commits on top of origin/$base, nothing to land"

  "${WGIT[@]}" push -q --force-with-lease -u origin "$branch" || die 5 "pushing $branch was rejected"
  [[ "$("${WGIT[@]}" rev-parse "$branch")" == "$("${WGIT[@]}" rev-parse "refs/remotes/origin/$branch")" ]] ||
    die 6 "origin/$branch does not match the local branch after the push"

  kv branch "$branch"
  kv worktree "$wt"
  kv head "$after"
  kv commits "$commits"
  kv rewritten "$([[ "$before" == "$after" ]] && echo no || echo yes)"
}

pr_state() {
  local out i
  command -v gh >/dev/null || { echo "unknown gh-not-on-path"; return; }
  for ((i = 1; i <= PR_TRIES; i++)); do
    if ! out="$(gh pr view "$1" --json state,url -q '.state + " " + .url' 2>&1)"; then
      if [[ "$out" == *"no pull requests found"* ]]; then
        echo none
      else
        echo "unknown $out"
      fi
      return
    fi
    [[ "$out" != MERGED* ]] || break
    ((i == PR_TRIES)) || sleep "$POLL_SECONDS"
  done
  echo "$out"
}

cmd_land() {
  parse_args "$@"
  resolve_branch_worktree "$arg"
  require_clean
  "${WGIT[@]}" fetch -q --no-recurse-submodules origin
  require_base

  local tip remote_tip old_main push_out
  tip="$("${WGIT[@]}" rev-parse "$branch")"
  remote_tip="$("${WGIT[@]}" rev-parse -q --verify "refs/remotes/origin/$branch" || true)"
  [[ "$remote_tip" == "$tip" ]] || die 2 "origin/$branch is not the local tip; run prepare first"
  "${WGIT[@]}" merge-base --is-ancestor "origin/$base" "$tip" ||
    die 4 "origin/$base moved since prepare; rerun prepare"

  old_main="$("${WGIT[@]}" rev-parse "origin/$base")"
  if ! push_out="$("${WGIT[@]}" push origin "$tip:refs/heads/$base" 2>&1)"; then
    # "cannot lock ref" is how GitHub answers when another push to the base lands while this one holds the ref.
    if [[ "$push_out" == *non-fast-forward* || "$push_out" == *"fetch first"* || "$push_out" == *"cannot lock ref"* ]]; then
      die 4 "origin/$base moved during the push; rerun prepare"
    fi
    die 5 "push to $base rejected:"$'\n'"$push_out"
  fi

  "${WGIT[@]}" fetch -q --no-recurse-submodules origin
  [[ "$("${WGIT[@]}" rev-parse "origin/$base")" == "$tip" ]] || die 6 "origin/$base is not $tip after the push"

  local pr
  pr="$(pr_state "$branch")"
  kv old_main "$old_main"
  kv main "$tip"
  kv pr_state "${pr%% *}"
  [[ "$pr" != *" "* ]] || kv pr_detail "${pr#* }"
  kv vercel_apps "$(vercel_apps_at "$tip" | paste -sd ' ' -)"
  if sous_changed "$old_main" "$tip"; then kv sous_update "$tip"; fi
}

# True when a landing on the default branch changed sous: apps/sous in the repo whose apps/sous/go.mod declares
# module apps/sous. Every machine then updates sous; a landing sous made itself starts that on its own.
sous_changed() {
  [[ "$base" == "$(default_base)" ]] || return 1
  git show "$2:apps/sous/go.mod" 2>/dev/null | grep -qx 'module apps/sous' || return 1
  [[ -n "$(git diff --ignore-submodules=none --name-only "$1" "$2" -- apps/sous)" ]]
}

# Polls the production deployment of one app for a commit until it reaches a final state. Prints the state and URL.
deploy_state() {
  local project="$1" sha="$2" deadline json url state err
  deadline=$((SECONDS + DEPLOY_TIMEOUT))
  err="$(mktemp)"
  while :; do
    if json="$(vercel ls "$project" --prod -m "githubCommitSha=$sha" --format json 2>"$err")"; then
      url="$(jq -r '.deployments[0].url // empty' <<<"$json")"
      state="$(jq -r '.deployments[0].state // empty' <<<"$json")"
      case "$state" in
        READY | ERROR | CANCELED)
          rm -f "$err"
          echo "$state $url"
          return
          ;;
      esac
    fi
    if ((SECONDS >= deadline)); then
      [[ ! -s "$err" ]] || cat "$err" >&2
      rm -f "$err"
      echo "${state:+TIMEOUT_}${state:-NOT_FOUND} ${url:-}"
      return
    fi
    sleep "$POLL_SECONDS"
  done
}

cmd_deploy() {
  local sha apps app result state url failed=0 caller_dir
  caller_dir="$("${CALLER_GIT[@]}" rev-parse --absolute-git-dir)"
  enter_primary
  git fetch -q --no-recurse-submodules origin
  # HEAD as an argument is the caller's.
  sha="$(git --git-dir="$caller_dir" rev-parse "${1:-origin/$(default_base)}")"
  apps="$(vercel_apps_at "$sha")"
  kv sha "$sha"
  kv vercel_apps "$(paste -sd ' ' - <<<"$apps")"
  [[ -n "$apps" ]] || return 0
  command -v vercel >/dev/null || die 2 "vercel is not on PATH; ask the user instead of installing it"

  while IFS= read -r app; do
    result="$(deploy_state "$(basename "$app")" "$sha")"
    state="${result%% *}"
    url="${result#* }"
    case "$state" in
      READY) kv "deploy.$app" "READY https://$url" ;;
      CANCELED) kv "deploy.$app" "SKIPPED (ignored build step) https://$url" ;;
      *)
        kv "deploy.$app" "$state${url:+ https://$url}"
        [[ "$state" != ERROR ]] || vercel inspect --logs "$url" >&2 || echo "rebase-merge: vercel inspect --logs failed" >&2
        failed=1
        ;;
    esac
  done <<<"$apps"
  ((failed == 0)) || die 7 "a production deploy failed or did not finish in ${DEPLOY_TIMEOUT}s"
}

# Prints in_use=<pid> cwd=<dir> command=<command> for each process that a worktree removal message names, so the agent
# can tell its own dev servers and test runners from the user's processes without looking them up.
report_in_use() {
  local pid cwd command
  for pid in $(grep -oE '\(pid [0-9]+\)' <<<"$1" | grep -oE '[0-9]+'); do
    command="$(ps -o command= -p "$pid" 2>/dev/null)" || continue
    cwd="$(lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')" || cwd=""
    kv in_use "$pid cwd=${cwd:-unknown} command=$command"
  done
}

# Stops the Nx daemon of $wt, which holds the folder. Which process that is comes from the system alone, not from the
# worktree: one of this user, whose folder is inside $wt, and whose command is node with the daemon's start file.
# nx daemon --stop is no way to do it, as that runs the nx of the worktree.
stop_nx_daemon() {
  local pid cwd i
  while IFS=$'\t' read -r pid cwd; do
    [[ "$cwd" == "$wt" || "$cwd" == "$wt"/* ]] || continue
    ps -ww -o command= -p "$pid" 2>/dev/null |
      grep -qE '^(.*/)?node (.*/)?nx/(dist/)?src/daemon/server/start\.js *$' || continue
    kill "$pid" 2>/dev/null || continue
    # One that outlives this shows up as in_use when the worktree is removed.
    for ((i = 0; i < 50; i++)); do
      kill -0 "$pid" 2>/dev/null || { kv nx_daemon_stopped "$pid"; break; }
      sleep 0.1
    done
  done < <(lsof -w -a -u "$(id -u)" -d cwd -Fpn 2>/dev/null |
    awk '/^p/ {pid = substr($0, 2)} /^n/ {print pid "\t" substr($0, 2)}')
}

cmd_cleanup() {
  parse_args "$@"
  branch="$arg"
  [[ -n "$branch" ]] || die 1 "usage: cleanup <branch> [--base BRANCH] [--worktree DIR]"
  [[ "$branch" != "$base" ]] || die 2 "refusing to delete $base"
  local tip rm_out others remote_rc=0
  enter_primary
  git fetch -q --no-recurse-submodules origin || die 1 "git fetch origin failed"
  require_base

  # Fall back to origin's copy, so a cleanup that stopped after deleting the local branch can run again.
  tip="$(git rev-parse -q --verify "refs/heads/$branch" || git rev-parse -q --verify "refs/remotes/origin/$branch")" ||
    die 2 "no branch $branch locally or on origin"
  git merge-base --is-ancestor "$tip" "origin/$base" || die 6 "$branch is not on origin/$base; land it first"

  find_worktree
  if [[ -n "$wt" ]]; then
    [[ "$wt" != "$primary" ]] || die 2 "$branch is checked out in the primary checkout"
    others="$(worktrees_on "$branch" | grep -vxF -- "$wt")" || true
    [[ -z "$others" ]] ||
      die 8 "$branch cannot be deleted while another worktree is on it, so $wt stays too:"$'\n'"$others"
    guard_worktree
    discard_go_work_sum "$wt" "${WGIT[@]}"
    stop_nx_daemon
    if command -v gwf >/dev/null; then
      # git worktree remove runs git status in the worktree, where a relative hooks path means a folder there.
      rm_out="$([[ "${WGIT[*]}" != *core.hooksPath=* ]] || turn_hooks_off; gwf rm -y -D "$wt" 2>&1)" || { report_in_use "$rm_out"; die 8 "gwf rm failed:"$'\n'"$rm_out"; }
    else
      rm_out="$(git -c core.hooksPath=/dev/null -c core.fsmonitor=false worktree remove "$wt" 2>&1 && git branch -d "$branch" 2>&1 && git worktree prune 2>&1)" ||
        die 8 "removing the worktree failed:"$'\n'"$rm_out"
    fi
    [[ ! -d "$wt" ]] || { report_in_use "$rm_out"; die 8 "the worktree $wt is still there:"$'\n'"$rm_out"; }
    kv worktree_removed "$wt"
  fi
  if git show-ref -q --verify "refs/heads/$branch"; then
    git branch -d "$branch" >/dev/null || die 8 "git branch -d $branch refused"
  fi
  kv branch_deleted "$branch"

  # Exit code 2 alone means origin has no such branch. Anything else is a network or auth error, not a deletion.
  git ls-remote -q --exit-code --heads origin "$branch" >/dev/null || remote_rc=$?
  case "$remote_rc" in
    0) git push -q origin --delete "$branch" || die 5 "deleting origin/$branch was rejected" ;;
    2) ;;
    *) die 1 "checking origin/$branch failed (git ls-remote exited $remote_rc); the remote branch may still exist" ;;
  esac
  kv remote_branch_deleted "$branch"

  [[ "$(git branch --show-current)" != "$base" ]] || discard_go_work_sum "$primary" git
  if [[ "$(git branch --show-current)" != "$base" ]]; then
    kv pulled "skipped (primary checkout is on $(git branch --show-current || echo 'a detached HEAD'))"
  elif [[ -n "$(git status --porcelain)" ]]; then
    kv pulled "skipped (primary checkout has uncommitted changes)"
  else
    git pull -q --ff-only || die 6 "git pull --ff-only failed in the primary checkout"
    kv pulled yes
  fi
  kv main "$(git rev-parse "origin/$base")"
}

case "${1:-}" in
  prepare | land | deploy | cleanup)
    cmd="$1"
    shift
    "cmd_$cmd" "$@"
    ;;
  *) die 1 "usage: rebase-merge.sh prepare|land|deploy|cleanup [branch|sha] [--base BRANCH] [--worktree DIR]" ;;
esac
