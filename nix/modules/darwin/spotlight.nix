{ lib, machine, ... }:
let
  home = machine.homeDirectory;
  # Folders that agents, package managers and builds rewrite all the time. Spotlight indexes them
  # in real time, so mds and mdworker keep the CPU and disk busy during agent work.
  # ~/projects is excluded whole, so Spotlight no longer finds notes in obsidian-vaults either.
  excluded = [
    "${home}/Library/Caches"
    "${home}/Library/Developer"
    "${home}/Library/pnpm"
    "${home}/Library/Application Support/Claude"
    "${home}/Library/Application Support/Codex"
    "${home}/Library/Application Support/Cursor"
    "${home}/Library/Application Support/Antigravity"
    "${home}/Library/Application Support/zen"
    "${home}/.cache"
    "${home}/.cargo"
    "${home}/.docker"
    "${home}/.local"
    "${home}/.npm"
    "${home}/.rustup"
    "${home}/go"
    "${home}/.claude"
    "${home}/.codex"
    "${home}/.cursor"
    "${home}/.gemini"
    "${home}/.grok"
    "${home}/projects"
  ];
  plistBuddy = "/usr/libexec/PlistBuddy";
  volumeConfig = "/System/Volumes/Data/.Spotlight-V100/VolumeConfiguration.plist";
in
{
  # These are the folders in System Settings > Spotlight > Search Privacy. macOS has no command
  # for that list, so edit the plist behind it and restart mds to load it. SIP blocks
  # `launchctl kickstart` on mds, so kill it and let launchd start it again. Missing folders are
  # skipped and picked up by a later switch. Writing the plist needs Full Disk Access for the
  # terminal that runs the switch; without it, warn and leave the switch alone.
  system.activationScripts.postActivation.text = ''
    if [ ! -r ${volumeConfig} ]; then
      echo >&2 "warning: cannot read ${volumeConfig}; give this terminal Full Disk Access to set Spotlight exclusions"
    else
      if ! ${plistBuddy} -c "Print :Exclusions" ${volumeConfig} >/dev/null 2>&1; then
        ${plistBuddy} -c "Add :Exclusions array" ${volumeConfig}
      fi
      spotlightExcluded=$(${plistBuddy} -c "Print :Exclusions" ${volumeConfig} | /usr/bin/sed -n 's/^    //p')
      spotlightChanged=0
      for dir in ${lib.escapeShellArgs excluded}; do
        if [ -d "$dir" ] && ! printf '%s\n' "$spotlightExcluded" | /usr/bin/grep -Fxq -- "$dir"; then
          echo >&2 "Excluding $dir from Spotlight..."
          ${plistBuddy} -c "Add :Exclusions: string $dir" ${volumeConfig}
          spotlightChanged=1
        fi
      done
      if [ "$spotlightChanged" = 1 ]; then
        /usr/bin/killall mds || echo >&2 "warning: could not restart mds; Spotlight picks up the exclusions after a reboot"
      fi
    fi
  '';
}
