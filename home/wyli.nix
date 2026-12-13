{ config, lib, pkgs, inputs, ... }:

{
  home.username = "wyli";
  home.homeDirectory = if pkgs.stdenv.hostPlatform.isDarwin then "/Users/wyli" else "/home/wyli";
  home.stateVersion = "25.11";

  imports = [
    inputs.rex.homeManagerModules.default
  ];

  # rex: on Linux, CLI + terminfo + personal server (linger is set on the
  # host, so it survives logout). On macOS the GUI app owns the server and
  # we only install the CLI from the flake's systemPackages — enabling the
  # HM module there would warn about ~/.ssh/config, which stays manual.
  # Remote access is plain ssh:// — no Tailscale Serve hop.
  programs.rex.enable = pkgs.stdenv.hostPlatform.isLinux;
  services.rex.enable = pkgs.stdenv.hostPlatform.isLinux;
  # No ssh TERM guard: it is a `Match exec` block with an unquoted %h, and
  # taking over ~/.ssh/config for it is more surface than the TERM nicety is
  # worth. `rex terminfo setup` can add it by hand if ssh-from-Rex breaks.
  programs.rex.sshGuard = false;

  # Shell-level dev parity with the NixOS hosts (modules/dev-env.nix). On
  # Linux those hooks come from the system fish profile; on macOS there is no
  # system module, so Home Manager owns zoxide's zsh hook and direnv's
  # nix-direnv integration instead.
  programs.direnv = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    nix-direnv.enable = true;
  };
  programs.zoxide = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    enableZshIntegration = true;
    enableFishIntegration = true;
  };

  # Agent CLIs (pi, omp) are npm/bun globals that self-update, so nix must not
  # own them — parity is PATH-level on scout-darwin
  # (environment.etc."zshenv.local" in hosts/scout-darwin/default.nix), not
  # home.file. The linux hosts keep homeDirectory from their host module.
}
