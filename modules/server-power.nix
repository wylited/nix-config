# Server power behaviour for always-on hosts that happen to be laptops.
#
# warden is a Vivianbook laptop doing server duty. NixOS defaults are laptop
# defaults, and on 2026-12-14 that cost us: the lid closed, logind suspended the
# box 13 s after a reset, and it sat asleep (no Tailscale, no ssh) for 7 h while
# looking "turned off" remotely. A server must never sleep on its own.
#
# So: refuse suspend/hibernate outright, ignore lid/suspend/power keys, and
# record AC/battery transitions in the journal so the next unplanned stop leaves
# evidence instead of silence.
{ pkgs, ... }:
let
  # Log AC adapter and battery state whenever it changes. Polling beats udev
  # here: ASUS ECs do not always emit power_supply change events, and 15 s
  # granularity is enough to correlate a stop with a power event.
  powerWatch = pkgs.writeShellScript "power-watch" ''
    set -eu
    last=""
    while :; do
      ac=$(cat /sys/class/power_supply/AC0/online 2>/dev/null || echo "?")
      status=$(cat /sys/class/power_supply/BAT0/status 2>/dev/null || echo "?")
      cap=$(cat /sys/class/power_supply/BAT0/capacity 2>/dev/null || echo "?")
      now="$ac $status $cap"
      if [ "$now" != "$last" ]; then
        echo "AC0/online=$ac BAT0/status=$status BAT0/capacity=$cap%" \
          | systemd-cat -t power-watch -p info
        last="$now"
      fi
      sleep 15
    done
  '';
in
{
  # ---- never sleep, never react to the lid or a stray key press ------------
  services.logind.settings.Login = {
    HandleLidSwitch = "ignore";
    HandleLidSwitchExternalPower = "ignore";
    HandleLidSwitchDocked = "ignore";
    HandleSuspendKey = "ignore";
    HandleHibernateKey = "ignore";
    HandlePowerKey = "ignore";
    IdleAction = "ignore";
  };

  systemd.sleep.settings.Sleep = {
    AllowSuspend = false;
    AllowHibernation = false;
    AllowHybridSleep = false;
    AllowSuspendThenHibernate = false;
  };

  # ---- keep the last seconds of a hard stop ---------------------------------
  # Default is 5 min, so an abrupt power cut loses up to 5 min of journal
  # entries: exactly the lines that would name the cause.
  services.journald.settings.Journal = {
    SyncIntervalSec = "30s";
  };

  # ---- leave a breadcrumb for power-path events ----------------------------
  systemd.services.power-watch = {
    description = "Record AC/battery transitions in the journal";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = "${powerWatch}";
      Restart = "always";
      RestartSec = "5s";
      # Only reads /sys and writes the journal.
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      NoNewPrivileges = true;
    };
  };
}
