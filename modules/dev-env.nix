# Shared NixOS developer CLI toolchain + fish/zoxide/direnv parity.
# Uses system-level fish interactiveShellInit rather than Home Manager
# programs.fish so existing ~/.config/fish/config.fish files are preserved.
{ pkgs, ... }:
{
  programs.fish = {
    enable = true;
    interactiveShellInit = ''
      if command -q zoxide
        zoxide init fish | source
      end
    '';
  };

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };

  environment.systemPackages = with pkgs; [
    gh
    zoxide
    ripgrep
    fd
    bat
    delta
    jq
    just
    tree
    tmux
    helix
    bottom
    dust
    fzf
    curl
    wget
    unzip
    rsync
    dnsutils
    python3
    nodejs_24
    bun
    uv
  ];
}
