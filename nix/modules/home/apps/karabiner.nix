{ config, machine, ... }:
{
  home.activation.restartKarabiner = config.lib.dag.entryAfter [ "linkGeneration" ] ''
    service="org.pqrs.service.agent.Karabiner-Console-User-Server"
    label=$(/bin/launchctl list | /usr/bin/awk -v service="$service" '$3 == service || $3 ~ ("^" service "-v[0-9]+$") { print $3; exit }')
    if [ -n "$label" ]; then
      /bin/launchctl kickstart -k "gui/$(/usr/bin/id -u)/$label"
    fi
  '';

  home.file.".config/karabiner".source =
    config.lib.file.mkOutOfStoreSymlink "${machine.repositoryDirectory}/karabiner";
}
