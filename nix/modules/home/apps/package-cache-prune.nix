{ config, machine, pkgs, ... }:
let
  mise = "${pkgs.unstable.mise}/bin/mise";
  # Fail the build when it is missing, so a Mac never ends up with a cleanup that skips uv unseen.
  monorepo = machine.monorepoDirectory or (throw
    "package-cache-prune.nix needs monorepoDirectory in nix/hosts/${machine.hostName}/machine.nix: the path of the monorepo checkout on this Mac.");

  script = pkgs.writeShellScript "package-cache-prune" ''
    set -uo pipefail
    failed=0
    prune() {
      echo "$(/bin/date '+%F %T') $1"
      shift
      "$@" || { echo "failed with exit code $?"; failed=1; }
    }

    cd "$HOME" || exit 1

    # pnpm keeps its store under PNPM_HOME when that is set, as in a login shell, and under
    # ~/Library/pnpm when it is not, as for a program launchd starts. A Mac can have both.
    prune "pnpm store of the login shell" \
      /usr/bin/env PNPM_HOME="${config.home.sessionVariables.PNPM_HOME}" ${mise} exec -- pnpm store prune
    prune "pnpm store of launchd programs" \
      /usr/bin/env -u PNPM_HOME ${mise} exec -- pnpm store prune

    # Run the uv version the monorepo pins: prune also deletes cache folders of formats it does
    # not know, so an older uv would empty the cache the projects use.
    prune "uv cache" ${mise} -C "${monorepo}" exec -- uv cache prune

    exit "$failed"
  '';
in
{
  # Every Sunday at 03:30, after the Nix collector (darwin/nix-gc.nix), delete the pnpm packages no
  # project uses and the unused uv cache entries.
  launchd.agents.package-cache-prune = {
    enable = true;
    config = {
      ProgramArguments = [ "${script}" ];
      EnvironmentVariables.MISE_EXEC_AUTO_INSTALL = "false";
      RunAtLoad = false;
      StartCalendarInterval = [ { Weekday = 0; Hour = 3; Minute = 30; } ];
      ProcessType = "Background";
      StandardOutPath = "${config.xdg.stateHome}/package-cache-prune.log";
      StandardErrorPath = "${config.xdg.stateHome}/package-cache-prune.log";
    };
  };
}
