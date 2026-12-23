{ config, pkgs, ... }:
let
  # Go's build cache has no size limit and only drops entries unused for 5 days. Worker worktrees,
  # -race builds and Windows cross-builds each add their own copy, which grew it to 22 GB.
  limitGB = 10;
  cacheDir = "${config.home.homeDirectory}/Library/Caches/go-build";

  script = pkgs.writeShellScript "go-cache-cap" ''
    set -euo pipefail
    [[ -d "${cacheDir}" ]] || exit 0
    size_kb=$(/usr/bin/du -sk "${cacheDir}" | /usr/bin/cut -f1)
    if (( size_kb > ${toString limitGB} * 1024 * 1024 )); then
      echo "$(/bin/date '+%F %T') go build cache at $(( size_kb / 1024 / 1024 )) GB, over ${toString limitGB} GB; cleaning"
      /usr/bin/find "${cacheDir}" -mindepth 2 -maxdepth 2 -type f \( -name '*-a' -o -name '*-d' \) -mmin +240 -delete
    fi
  '';
in
{
  # Go reads this file on every run, whatever started it: a shell, launchd or a sous worker.
  # Without -trimpath the source path is part of each package's cache key, so every worktree
  # compiled and cached its own copy of the same code. A GOFLAGS environment variable still
  # replaces this value, as the sous probe scripts do.
  home.file."Library/Application Support/go/env".text = ''
    GOFLAGS=-trimpath
  '';

  launchd.agents.go-cache-cap = {
    enable = true;
    config = {
      ProgramArguments = [ "${script}" ];
      RunAtLoad = false;
      StartCalendarInterval = [ { Minute = 0; } ];
      ProcessType = "Background";
      StandardOutPath = "${config.xdg.stateHome}/go-cache-cap.log";
      StandardErrorPath = "${config.xdg.stateHome}/go-cache-cap.log";
    };
  };
}
