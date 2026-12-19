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
    ../../modules/git.nix         # system git identity (/etc/gitconfig) — commits link to wylited
    ../../modules/hardening.nix   # fleet baseline: key-only sshd + journald caps
    ../../modules/ssh-fleet.nix   # canonical wylited SSH key + fleet host keys
    ../../modules/dev-env.nix     # shared dev CLI tools + fish/zoxide/direnv
    ../../modules/ingress.nix     # caddy + *.ts.wyli.tech wildcard (deSEC DNS-01)
    ../../modules/vaultwarden.nix # vault.ts.wyli.tech — loopback :8222 + dump
    ../../modules/caldav.nix      # radicale CalDAV/CardDAV (:5232)
    ../../modules/calino.nix      # cal.ts.wyli.tech UI (:8423)
    ../../modules/borg-backup.nix # daily encrypted borg -> eez157 (lab-nixos)
    ../../modules/backup-status.nix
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
  networking.firewall.allowedTCPPorts = [ 22 ];

  zramSwap.enable = true;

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

  # Fleet keys: wylited pubkey lives in modules/ssh-fleet.nix; add warden's
  # unattended fleet key so warden can SSH directly into pi.
  users.users.wyli = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" ];
    shell = pkgs.fish;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOgNR/udHbC5p7tZCYfmbsXewFvyLzz+d5aH6ngGAfJz wyli@warden-fleet"
    ];
  };
  # headless bring-up: no password hash exists, so sudo must not ask for one.
  security.sudo.wheelNeedsPassword = false;

  environment.systemPackages = with pkgs; [
    libraspberrypi   # raspinfo, vcgencmd etc.
  ];

  # ================= core always-on services (moved from warden) ===========
  wyli.ingress.routes = {
    "cal.ts.wyli.tech" = 8423;
  };

  services.calino.enable = true;
  # Bootstrap window CLOSED: the single account (wylited@gmail.com) exists and
  # has 2FA. SIGNUPS_ALLOWED stays false and invites are off (no SMTP). Re-open
  # only to add another account, then flip this back and redeploy.
  services.vaultwarden-bootstrap.enable = false;
  # Static HTML/JS/CSS only (zero binaries); substitute the Hydra-cached
  # x86_64-linux build instead of OOM-ing webpack on the 8 GB Pi.
  services.vaultwarden.webVaultPackage =
    inputs.nixpkgs.legacyPackages.x86_64-linux.vaultwarden-webvault;

  services.anki-sync-server = {
    enable = true;
    address = "127.0.0.1";
    port = 27701;
    users = [
      { username = "wyli"; passwordFile = "/etc/nix/anki-passwd"; }
    ];
  };

  services.caddy.virtualHosts = {
    "https://vault.ts.wyli.tech" = {
      useACMEHost = "ts.wyli.tech";
      extraConfig = ''
        @not_tailnet not remote_ip 100.64.0.0/10 127.0.0.1/32 ::1/128
        respond @not_tailnet 404

        reverse_proxy 127.0.0.1:8222 {
          header_up X-Real-IP {remote_host}
        }
      '';
    };

    "https://dav.ts.wyli.tech" = {
      useACMEHost = "ts.wyli.tech";
      extraConfig = ''
        @not_tailnet not remote_ip 100.64.0.0/10 127.0.0.1/32 ::1/128
        respond @not_tailnet 404

        reverse_proxy 127.0.0.1:5232
        @cors_preflight {
          method OPTIONS
          header Origin *
        }
        respond @cors_preflight 204
        header Access-Control-Allow-Origin "*"
        header Access-Control-Allow-Methods "GET, HEAD, PUT, POST, PROPFIND, PROPPATCH, REPORT, OPTIONS, DELETE, MKCOL, MKCALENDAR, MOVE, COPY"
        header Access-Control-Allow-Headers "Authorization, Depth, Content-Type, If-Match, If-None-Match, Prefer"
        header Access-Control-Expose-Headers "ETag, DAV"
      '';
    };

    "https://anki.ts.wyli.tech" = {
      useACMEHost = "ts.wyli.tech";
      extraConfig = ''
        @not_tailnet not remote_ip 100.64.0.0/10 127.0.0.1/32 ::1/128
        respond @not_tailnet 404

        reverse_proxy 127.0.0.1:27701 {
          transport http {
            read_buffer 512k
          }
        }
      '';
    };
  };

  system.stateVersion = "26.05";

  # Off-box backup (daily, encrypted, eez157) + second copy of Vaultwarden -> warden.
  services.homelabBackup = {
    enable = true;
    repo = "pi";
    paths = [
      "/var/backup/vaultwarden"
      "/var/lib/radicale"
      "/var/backup/anki"
      "/var/lib/acme"
      "/var/lib/tailscale"
      "/var/lib/nixos"
      "/etc/nix"
      "/etc/ssh"
      "/home/wyli"
    ];
    exclude = [
      "/home/wyli/.cache"
      "/home/wyli/.local/bin/agy"
      "/home/wyli/.bun"
      "/home/wyli/.t3/runtime"
      "*/node_modules"
      "*/result"
    ];
    preHook = ''
      ${config.systemd.package}/bin/systemctl start vaultwarden-dump.service anki-backup.service
    '';
  };

  systemd.tmpfiles.rules = [ "d /var/backup/anki 0700 root root -" ];
  systemd.services.anki-backup = {
    description = "Consistent Anki database and media snapshot for Borg";
    serviceConfig = { Type = "oneshot"; UMask = "0077"; };
    script = ''
      # Anki holds media.db with exclusive locking, so take the short copy
      # while the sync server is stopped. Always bring it back on failure.
      ${config.systemd.package}/bin/systemctl stop anki-sync-server.service
      trap '${config.systemd.package}/bin/systemctl start anki-sync-server.service' EXIT
      ${pkgs.python3}/bin/python3 ${../../modules/sqlite-snapshot.py} tree \
        /var/lib/private/anki-sync-server /var/backup/anki
    '';
  };

  services.borgbackup.jobs.vaultwarden-warden = {
    repo = "ssh://borg@100.68.142.0/var/lib/borgbackup/vaultwarden";
    paths = [ "/var/backup/vaultwarden" "/var/backup/anki" ];
    encryption = {
      mode = "repokey-blake2";
      passCommand = "cat /etc/nix/borg-warden-passphrase";
    };
    environment = {
      BORG_RSH = "ssh -i /etc/nix/borg-warden_ed25519 -o StrictHostKeyChecking=yes";
    };
    compression = "auto,zstd";
    startAt = "*-*-* 04:20:00 Asia/Hong_Kong";
    persistentTimer = true;
    preHook = ''
      ${config.systemd.package}/bin/systemctl start vaultwarden-dump.service anki-backup.service
    '';
    prune.keep = {
      daily = 7;
      weekly = 4;
      monthly = 6;
    };
  };
}
