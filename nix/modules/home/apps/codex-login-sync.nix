{ config, lib, pkgs, ... }:
let
  cfg = config.codexLoginSync;
  stateDir = "${config.xdg.stateHome}/codex-login-sync";

  # The gateway host's Codex login files, relative to the ssh user's profile. activeAuth is the
  # file ai-gateway reads on every request (its task's -CodexAuthPath), so replacing it switches
  # the account without a restart. Each Mac keeps its own login in its own slot folder, and
  # marker names the slot that activeAuth was last copied from.
  activeAuth = ''.codex\auth.json'';
  marker = ''.codex-login-sync\active'';
  slotDir = slot: ".codex-${slot}";
  otherSlot = if cfg.slot == "main" then "fallback" else "main";

  # Runs PowerShell on the gateway host. -EncodedCommand keeps quoting out of the ssh and cmd.exe
  # layers.
  remoteFn = ''
    remote() {
      ssh "''${ssh_opts[@]}" "$host" "powershell -NoProfile -NonInteractive -EncodedCommand $(
        printf '$ProgressPreference="SilentlyContinue"; $ErrorActionPreference="Stop"; Set-Location $env:USERPROFILE; %s' "$1" |
          iconv -f UTF-8 -t UTF-16LE | base64 | tr -d '\n')" 2>/dev/null | tr -d '\r'
    }
  '';

  script = pkgs.writeShellScript "codex-login-sync" ''
    set -uo pipefail
    export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.jq pkgs.gnused ]}:/opt/homebrew/bin:/usr/bin:/bin

    log() { printf '%s %s\n' "$(date '+%F %T')" "$*"; }
    fail() { log "$*"; exit 1; }

    host=$(sed -nE 's/^CODEX_LOGIN_SYNC_HOST=["'"'"']?([^"'"'"']*)["'"'"']?$/\1/p' ${lib.escapeShellArg config.secrets.envFile} 2>/dev/null | tail -1)
    [[ -n $host ]] || fail "no CODEX_LOGIN_SYNC_HOST in ${config.secrets.envFile}"

    ssh_opts=(-o BatchMode=yes -o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    ${remoteFn}

    # 1. A one-line chat keeps the login fresh: codex refreshes the token in ~/.codex/auth.json
    # when it is due. The session log of that chat holds the account's rate limits.
    # codex exec reads stdin when it is not a terminal, so it gets /dev/null and a time limit.
    out=$(cd "$work" && timeout 300 codex exec --json --skip-git-repo-check "Reply with exactly: ok" </dev/null 2>&1)
    rc=$?
    thread=$(jq -Rr 'fromjson? | select(.type == "thread.started") | .thread_id' <<<"$out" | head -1)
    limits=null
    if [[ -n $thread ]]; then
      rollout=$(find "$HOME/.codex/sessions" -name "*$thread.jsonl" | head -1)
      [[ -n $rollout ]] && limits=$(jq -c 'select(.type == "event_msg" and .payload.type == "token_count")
        | .payload.rate_limits // empty' "$rollout" | tail -1)
      [[ -n $limits ]] || limits=null
    fi

    # Limited when Codex says a limit was reached, a window is at 100%, or the chat failed on a
    # usage limit. resets_at is the latest reset among the full windows, null when unknown.
    limited=$(jq -r '(.rate_limit_reached_type != null)
      or ([.primary, .secondary | select(. != null) | .used_percent >= 100] | any)' <<<"$limits")
    if (( rc != 0 )) && grep -qiE 'usage limit|rate limit|too many requests' <<<"$out"; then limited=true; fi
    if [[ $limited != true ]] && (( rc != 0 )); then
      fail "codex exec failed (exit $rc): $(tail -3 <<<"$out" | tr '\n' ' ')"
    fi
    resets_at=$(jq -r '[.primary, .secondary | select(. != null and .used_percent >= 100) | .resets_at] | max' <<<"$limits")
    used=$(jq -r '[.primary, .secondary | select(. != null) | "\(.window_minutes)m=\(.used_percent)%"] | join(" ")' <<<"$limits")
    jq -cn --argjson limited "$limited" --argjson resets "$resets_at" '{limited: $limited, resets_at: $resets, checked_at: now | floor}' \
      >"$work/status.json"

    # 2. Copy this Mac's login and status into its slot on the gateway host. Files land as .new
    # and are moved into place, so a reader never sees half a file.
    mine=${slotDir cfg.slot}
    remote "New-Item -ItemType Directory -Force '$mine', '.codex', '.codex-login-sync' | Out-Null" >/dev/null ||
      fail "cannot reach $host"
    scp -q "''${ssh_opts[@]}" "$HOME/.codex/auth.json" "$host:$mine/auth.json.new" &&
      scp -q "''${ssh_opts[@]}" "$work/status.json" "$host:$mine/status.json.new" || fail "copy to $host failed"
    # Also reads when each slot's access token expires, from the token's own exp claim. Only the
    # timestamp leaves the host, never the token.
    state=$(remote "Move-Item -Force '$mine\auth.json.new' '$mine\auth.json'; Move-Item -Force '$mine\status.json.new' '$mine\status.json'
      function Exp(\$p) { if (Test-Path \$p) { \$t = (Get-Content -Raw \$p | ConvertFrom-Json).tokens.access_token.Split('.')[1].Replace('-', '+').Replace('_', '/')
        \$t += '=' * ((4 - \$t.Length % 4) % 4); ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(\$t)) | ConvertFrom-Json).exp } }
      'active=' + \$(if (Test-Path '${marker}') { (Get-Content -Raw '${marker}').Trim() })
      'other=' + \$(if (Test-Path '${slotDir otherSlot}\status.json') { (Get-Content -Raw '${slotDir otherSlot}\status.json').Trim() })
      'exp_main=' + (Exp '${slotDir "main"}\auth.json'); 'exp_fallback=' + (Exp '${slotDir "fallback"}\auth.json')") ||
      fail "cannot update the ${cfg.slot} slot on $host"
    active=$(sed -n 's/^active=//p' <<<"$state")
    declare -A exp=([main]=$(sed -n 's/^exp_main=//p' <<<"$state") [fallback]=$(sed -n 's/^exp_fallback=//p' <<<"$state"))
    now=$(date +%s)
    # A login whose copy expires within this many seconds is not switched to.
    min_left=$((12 * 3600))
    fresh() { [[ ''${exp[$1]} =~ ^[0-9]+$ ]] && (( ''${exp[$1]} - now > min_left )); }

    # 3. Pick the login the gateway uses. main: its own while it has quota, else fallback while
    # fallback has quota and a copy that does not expire soon; otherwise nothing changes.
    # fallback: only refreshes the gateway copy while fallback is the active login; main makes
    # every switch.
    target=
    ${if cfg.slot == "main" then ''
      other=$(sed -n 's/^other=//p' <<<"$state")
      other_limited=$(jq -r 'if . == null then false
        else .limited and (.resets_at == null or .resets_at > (now | floor)) end' <<<"''${other:-null}" 2>/dev/null || echo false)
      if [[ $limited != true ]] && fresh main; then
        target=main
      elif [[ $other_limited != true ]] && fresh fallback; then
        target=fallback
      fi

      # The gateway's copy of a login stops working when its token expires, and only the Mac
      # that owns the login can renew it. Warn a day ahead, while there is time to wake that Mac.
      in_use=''${target:-$active}
      if [[ -n $in_use ]] && [[ ''${exp[$in_use]} =~ ^[0-9]+$ ]] && (( ''${exp[$in_use]} - now < 24 * 3600 )); then
        until=$(date -d "@''${exp[$in_use]}" '+%F %H:%M')
        log "the gateway's $in_use login expires at $until"
        if command -v terminal-notifier >/dev/null; then
          terminal-notifier -title "Codex login for ai-gateway expires soon" \
            -message "The $in_use login expires at $until. Wake the Mac that owns it so it can renew." \
            -group codex-login-sync-expiry -sound default
        fi
      fi
    '' else ''
      [[ $active == fallback ]] && target=fallback
    ''}

    if [[ -n $target ]]; then
      remote "if (-not (Test-Path '${activeAuth}.before-sync') -and (Test-Path '${activeAuth}')) { Copy-Item '${activeAuth}' '${activeAuth}.before-sync' }
        Copy-Item -Force '${slotDir "$target"}\auth.json' '${activeAuth}.new'; Move-Item -Force '${activeAuth}.new' '${activeAuth}'
        Set-Content -NoNewline -Path '${marker}' -Value '$target'" >/dev/null || fail "cannot switch $host to $target"
    fi

    expiry() { [[ ''${exp[$1]} =~ ^[0-9]+$ ]] && date -d "@''${exp[$1]}" '+%m-%d %H:%M' || echo none; }
    note="${cfg.slot} limited=$limited ($used) active=''${active:-none} expires main=$(expiry main) fallback=$(expiry fallback)"
    if [[ -z $target ]]; then
      log "$note, gateway login unchanged"
    elif [[ $target != "$active" ]]; then
      log "$note, switched gateway login to $target"
    else
      log "$note, refreshed gateway login ($target)"
    fi
  '';
in
{
  options.codexLoginSync = {
    enable = lib.mkEnableOption ''
      keeping this Mac's Codex login fresh and copying it to the ai-gateway host over ssh. The
      ssh destination is CODEX_LOGIN_SYNC_HOST in the host's gitignored secrets.envFile
    '';

    slot = lib.mkOption {
      type = lib.types.enum [ "main" "fallback" ];
      description = ''
        This Mac's account. The gateway uses main while it has quota, and fallback while main is
        limited, as long as each copy has over 12 h left before its token expires. When neither
        is usable the gateway login stays as it is.
      '';
    };

    interval = lib.mkOption {
      type = lib.types.ints.positive;
      default = 3600;
      description = "Seconds between runs.";
    };
  };

  config = lib.mkIf cfg.enable {
    launchd.agents.codex-login-sync = {
      enable = true;
      config = {
        ProgramArguments = [ "${script}" ];
        RunAtLoad = true;
        StartInterval = cfg.interval;
        # Codex rewrites auth.json only when it renews the token, also during your own Codex use,
        # so this copies a renewed token to the gateway host at once instead of at the next run.
        WatchPaths = [ "${config.home.homeDirectory}/.codex/auth.json" ];
        ProcessType = "Background";
        StandardOutPath = "${stateDir}.log";
        StandardErrorPath = "${stateDir}.log";
      };
    };
  };
}
