{ ... }:
{
  imports = [
    ../../modules/home/base.nix
    ../../modules/home/pkgs.nix
    ../../modules/home/secrets.nix

    ../../modules/home/apps/aerospace.nix
    ../../modules/home/apps/karabiner.nix
    ../../modules/home/apps/pngpaste.nix
    ../../modules/home/apps/herdr.nix
    ../../modules/home/apps/mise.nix
    ../../modules/home/apps/go.nix
    ../../modules/home/apps/git.nix
    ../../modules/home/apps/zsh.nix
    ../../modules/home/apps/homebrew.nix
    ../../modules/home/apps/agents.nix
    ../../modules/home/apps/claude.nix
    ../../modules/home/apps/sous.nix
    ../../modules/home/apps/eza.nix
    ../../modules/home/apps/bat.nix
    ../../modules/home/apps/pnpm.nix
    ../../modules/home/apps/nx.nix
    ../../modules/home/apps/python.nix
    ../../modules/home/apps/package-cache-prune.nix
    ../../modules/home/apps/ghostty.nix
    ../../modules/home/apps/terminal.nix
    ../../modules/home/apps/peco.nix
    ../../modules/home/apps/pi.nix
    ../../modules/home/apps/nvim.nix
    ../../modules/home/apps/fzf.nix
    ../../modules/home/apps/ripgrep.nix
    ../../modules/home/apps/k8s.nix
    ../../modules/home/apps/opentofu.nix
    ../../modules/home/apps/bt-battery-alert.nix
    ../../modules/home/apps/codex-login-sync.nix
  ];

  # The Air's Codex account is the gateway's fallback; the mac mini's is main and runs hourly.
  codexLoginSync = {
    enable = true;
    slot = "fallback";
    # Every 6 h, so a few hours awake are enough to run it; the copy on the gateway host stays
    # valid about 2 days after the Air renews its token.
    interval = 21600;
  };
}
