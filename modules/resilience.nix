# Unattended-uptime layer for warden: reboot out of hangs, recover from a dead
# network, and make silence audible.
#
# Context: warden is a laptop on a desk that has to stay up unattended for
# weeks. Its failure history is (1) a hard power-path stop with no logs,
# (2) a 7 h accidental suspend (now impossible, see server-power.nix),
# (3) an SMU clamp that made it crawl, (4) one USB Ethernet dongle as its only
# network path. Nothing here can press the power button — that needs the BIOS
# "Restore AC Power Loss" setting — but everything else can be automated.
{ config, lib, pkgs, ... }:
let
  netRecovery = pkgs.writeShellApplication {
    name = "warden-net-recovery";
    # No errexit: these loops must survive individual probe failures instead of
    # dying on the first nonzero status (writeShellApplication adds it by default).
    bashOptions = [ "nounset" "pipefail" ];
    runtimeInputs = [
      config.systemd.package
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.gnused
      pkgs.iproute2
      pkgs.iputils
      pkgs.jq
      pkgs.tailscale
    ];
    text = builtins.readFile ./warden-net-recovery.sh;
  };

  health = pkgs.writeShellApplication {
    name = "warden-health";
    bashOptions = [ "nounset" "pipefail" ];
    runtimeInputs = [
      config.systemd.package
      pkgs.coreutils
      pkgs.curl
      pkgs.gnused
      pkgs.util-linux
    ];
    text = builtins.readFile ./warden-health.sh;
  };
in
{
  # ---- survive kernel failure instead of hanging dark ----------------------
  # kernel.panic=10 reboots 10 s after a real panic. panic_on_oops is
  # deliberately NOT set: a repeatable oops in a boot-path driver (this box has a
  # dead dGPU and early amdgpu KMS) would become an unrecoverable panic->reboot
  # loop, and systemd-boot here has no boot counting or automatic rollback.
  boot.kernel.sysctl = {
    "kernel.panic" = 10;
  };

  # AMD southbridge TCO watchdog: systemd arms /dev/watchdog0 and pets it, so a
  # frozen kernel or wedged systemd is reset by hardware.
  boot.kernelModules = [ "sp5100_tco" ];
  # NOTE: system.conf.d changes are only read by a manager re-exec (or reboot);
  # `systemctl daemon-reexec` after the switch arms the 30 s runtime watchdog.
  systemd.settings.Manager = {
    RuntimeWatchdogSec = "30s";
    RebootWatchdogSec = "10min";
  };

  # The HDMI output is left scan-out on an unattended desk; blank the VT console
  # after a minute without keyboard input (any key wakes it). Only affects the
  # text console, not a graphical session.
  boot.kernelParams = [ "consoleblank=60" ];

  # ---- services must never give up ----------------------------------------
  # systemd's default rate limit (5 starts / interval) parks a crash-looping
  # unit in "failed" until a human intervenes. Disable the limit for the units
  # warden cannot do without.
  systemd.services = {
    # Explicit RestartSec because unlimited restarts + a very short delay would
    # become a hot CPU loop on this power envelope.
    tailscaled = {
      startLimitIntervalSec = lib.mkForce 0;
      serviceConfig.RestartSec = "5s";
    };
    caddy = {
      startLimitIntervalSec = lib.mkForce 0;
      serviceConfig = {
        RestartSec = lib.mkForce "30s";
        # The vendor unit refuses to restart on exit status 1 (bad Caddyfile);
        # for unattended uptime, keep retrying slowly instead of going dark.
        RestartPreventExitStatus = lib.mkForce "";
      };
    };
    immich-server = {
      startLimitIntervalSec = lib.mkForce 0;
      serviceConfig.RestartSec = lib.mkForce "5s";
    };
    # t3server also exits cleanly on some internal conditions; restart on any
    # exit. Note restartIfChanged = false (see codex-vpn.nix), so this takes
    # effect on t3server's next restart rather than during the switch.
    t3server = {
      startLimitIntervalSec = lib.mkForce 0;
      serviceConfig.Restart = lib.mkForce "always";
    };
  };

  # ---- repair or reboot when the only network path dies -------------------
  systemd.services.warden-net-recovery = {
    description = "Repair or reboot warden when the network path stays broken";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" "tailscaled.service" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      ExecStart = "${netRecovery}/bin/warden-net-recovery";
      Type = "simple";
      Restart = "always";
      RestartSec = "30s";
      StateDirectory = "warden-net-recovery";
      ProtectHome = true;
      PrivateTmp = true;
      # It restarts NetworkManager/tailscaled and may reboot, so no deeper
      # sandboxing than the above.
    };
  };

  # ---- heartbeat + condition alerts ---------------------------------------
  systemd.services.warden-health = {
    description = "Push a heartbeat and alert on warden health conditions";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${health}/bin/warden-health";
      TimeoutStartSec = "180s";
      StateDirectory = "warden-health";
      ProtectHome = true;
      PrivateTmp = true;
    };
  };

  # Discoverable home for the alerting endpoints (filled in by hand, never git).
  systemd.tmpfiles.rules = [
    "d /etc/warden-alert 0755 root root -"
  ];

  systemd.timers.warden-health = {
    description = "Run warden-health every 5 minutes";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "3min";
      OnUnitInactiveSec = "5min";
      AccuracySec = "1min";
    };
  };
}
