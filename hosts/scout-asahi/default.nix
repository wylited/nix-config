# scout-asahi (sa) — NixOS on the M1 Pro (plan 05). EVAL STUB.
# Missing (add before install):
#   inputs.nixos-apple-silicon (github:nix-community/nixos-apple-silicon)
#   -> hardware.asahi.enable = true; + their bootloader modules (m1n1/u-boot,
#      NOT systemd-boot — the line below only keeps this stub eval-clean).
{ config, pkgs, inputs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../modules/git.nix       # system git identity (/etc/gitconfig) — commits link to wylited
    ../../modules/ssh-fleet.nix # canonical wylited SSH key + fleet host keys
    ../../modules/dev-env.nix   # shared dev CLI tools + fish/zoxide/direnv
  ];

  boot.loader.systemd-boot.enable = true;   # TODO: replace with apple-silicon boot chain

  networking.hostName = "scout-asahi";
  networking.networkmanager.enable = true;

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.gc = { automatic = true; dates = "weekly"; options = "--delete-older-than 30d"; };
  nix.settings.auto-optimise-store = true;

  services.tailscale = {
    enable = true;
    openFirewall = true;
    useRoutingFeatures = "client";
    # first boot: `sudo tailscale up` interactively (no authkey infra left).
  };

  services.openssh = {
    enable = true;
    settings.PasswordAuthentication = false;
  };

  users.users.wyli = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" ];
    shell = pkgs.fish;
  };

  # Role (plan 03): native aarch64-linux builder for rpi5 images:
  #   nix.buildMachines / serve as builder target for scout-darwin

  system.stateVersion = "26.05";
}
