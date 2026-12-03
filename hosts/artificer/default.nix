# artificer (an) — the rpi5, 8 GB, NixOS sd-image (plan 03). Hosting deferred
# until first flash; everything needed to build + flash + first-boot is ready.
#
# Route (decided 2026-10-11): build the image on warden via binfmt
# (scripts/provision-artificer.sh), dd to SD or USB SSD, boot ethernet, then
# `nixos-rebuild --target-host artificer-nixos` from warden. nixos-anywhere
# deliberately skipped — Pi kernels + kexec is the flaky combo, and this
# sd-image module already owns the Pi-5 firmware/boot files.
#
# Pi 5 support in the pinned nixpkgs (20260720) VERIFIED 2026-10-11: the
# sd-image module ships a [pi5] config.txt section (enable_uart=0, the UART
# ghost-input workaround), universal ubootRaspberryPiAarch64 u-boot.bin, and
# all bcm2712 DTBs (rpi-5-b, 500, cm5) into the firmware partition — no
# dedicated unstable input needed.
#
# Wired for first boot (no display, no password):
#   • ethernet DHCP via NetworkManager; WiFi firmware baked in — HDMI+keyboard
#     autologins wyli, then `nmcli device wifi connect <SSID>` for wifi-only spots
#   • ssh key-only, the wylited key baked in (wyli + root)
#   • passwordless sudo for wyli (headless bring-up tradeoff)
#   • tailscale: `sudo tailscale up` interactively after ssh
#   • external disk for storage-transfer work: DEFERRED by decision (2026-10-11)
#     — attach later as a plain mount + whatever service needs it
{ config, lib, pkgs, inputs, ... }:

{
  imports = [
    "${inputs.nixpkgs}/nixos/modules/installer/sd-card/sd-image-aarch64.nix"
    ./hardware-configuration.nix
    ../../modules/git.nix       # system git identity (/etc/gitconfig) — commits link to wylited
    ../../modules/hardening.nix # fleet baseline: key-only sshd + journald caps
    ../../modules/borg-backup.nix # daily encrypted borg -> eez157 (lab-nixos)
  ];

  # ================= resilience (SD card is the only disk) ===================
  # Journal cap: 64 MiB today, but nothing stopped growth and the SD card is
  # also /. Hard ceiling + retention so a chatty unit can't fill the card.
  services.journald.settings.Journal = {
    SystemMaxUse = "200M";
    MaxRetentionSec = "30day";
  };

  sdImage.compressImage = true;            # .img.zst out
  boot.zfs.forceImportRoot = false;        # silence 26.11 default warning (no zfs on this host)

  # Pi boots via firmware + extlinux, not systemd-boot:
  boot.loader.generic-extlinux-compatible.enable = true;

  networking.hostName = "artificer-nixos";
  networking.networkmanager.enable = true; # ethernet DHCP out of the box

  # WiFi fallback (Pi 5 = same CYW43455 as Pi 4): brcmfmac is in the generic
  # aarch64 kernel (arm64 defconfig, as module) but the image ships no
  # firmware by default — this package brings the RPi-Distro blobs + the
  # Pi-5 nvram (brcmfmac43455-sdio.raspberrypi,5-model-b.txt).
  hardware.firmware = [ pkgs.raspberrypiWirelessFirmware ];

  # headless recovery: HDMI + keyboard drops straight into a wyli shell
  # (the image has NO passwords — ssh stays key-only), then:
  #   nmcli device wifi connect <SSID> password <pw>
  services.getty.autologinUser = "wyli";

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.gc = { automatic = true; dates = "weekly"; options = "--delete-older-than 30d"; };

  services.tailscale = {
    enable = true;
    openFirewall = true;
    useRoutingFeatures = "client";
  };

  services.openssh = {
    enable = true;
    # baseline (PasswordAuthentication/KbdInteractiveAuthentication false,
    # PermitRootLogin prohibit-password) lives in modules/hardening.nix
  };

  # mDNS so `ssh wyli@artificer-nixos.local` resolves on the LAN; the bare
  # `artificer-nixos` name is MagicDNS over the tailnet. Address publishing is
  # avahi's default, so no [publish] overrides are needed.
  services.avahi = {
    enable = true;
    openFirewall = true;
    nssmdns4 = true;
  };

  # key baked in — this is the ONLY way in on first boot (no display, no password)
  users.users.wyli = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" ];
    shell = pkgs.fish;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBuAd/BlQgZGZZ+6iAr0wsolROisfVsuvp+4h3KaARLJ wylited"
    ];
  };
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBuAd/BlQgZGZZ+6iAr0wsolROisfVsuvp+4h3KaARLJ wylited"
  ];
  # headless bring-up: no password hash exists, so sudo must not ask for one.
  security.sudo.wheelNeedsPassword = false;

  programs.fish.enable = true;

  environment.systemPackages = with pkgs; [
    libraspberrypi   # raspinfo, vcgencmd etc.
  ];

  system.stateVersion = "26.05";

  # ================= borg target: second copy of warden's vaultwarden =======
  # The Pi serves exactly ONE repo, scoped to the key in hosts/warden
  # (/etc/nix/borg-pi_ed25519). `borg serve --restrict-to-repository` means
  # that key cannot read or write anything else on the Pi, and the 10G quota
  # bounds SD-card use. Not append-only: warden prunes its own archives
  # (7d/4w/6m), which needs delete rights; ransomware-grade immutability is
  # out of scope here.
  services.borgbackup.repos.vaultwarden = {
    path = "/var/lib/borgbackup/vaultwarden";
    authorizedKeys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDSh8vCudp+4BeMOFQxe5mtS/rdWM5IH4HrkuOAs9Ns4 warden-borg-pi"
    ];
    quota = "10G";
  };

  # Off-box backup (daily, encrypted, eez157). Pi state is tiny.
  services.homelabBackup = {
    enable = true;
    repo = "pi";
    paths = [
      "/var/lib/tailscale"
      "/var/lib/nixos"
      "/var/lib/nsd" # authoritative ts.wyli.tech zone
      "/var/lib/caddy"
      "/etc/nix"
      "/etc/ssh"
      "/home/wyli"
    ];
    exclude = [ "/home/wyli/.cache" "/home/wyli/.local/bin/agy" "*/node_modules" "*/result" ];
  };
}
