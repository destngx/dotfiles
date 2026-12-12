{ ... }:
{
  imports = [
    ./base.nix
    ./firewall.nix
    ./homebrew.nix
    ./nix-gc.nix
    ./spotlight.nix
    ./tailscale.nix
  ];
}
