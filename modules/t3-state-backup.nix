{ pkgs, ... }:
{
  systemd.tmpfiles.rules = [
    "d /var/backup/t3 0700 root root -"
    "d /var/backup/scout 0700 root root -"
  ];

  systemd.services.t3-state-backup = {
    description = "Consistent SQLite snapshots of T3 thread history";
    serviceConfig = { Type = "oneshot"; UMask = "0077"; };
    script = ''
      ${pkgs.python3}/bin/python3 ${./sqlite-snapshot.py} file \
        /home/wyli/.t3/userdata/statev2.sqlite /var/backup/t3/warden.sqlite
      if [ -f /home/wyli/.t3-web/userdata/statev2.sqlite ]; then
        ${pkgs.python3}/bin/python3 ${./sqlite-snapshot.py} file \
          /home/wyli/.t3-web/userdata/statev2.sqlite /var/backup/t3/warden-web-legacy.sqlite
      fi
    '';
  };

  # This job is independent of the critical Borg job. An asleep Mac leaves
  # the previous copy available and does not block server backups.
  systemd.services.scout-state-backup = {
    description = "Copy Mac T3 history and settings to warden over Tailscale SSH";
    after = [ "network-online.target" "tailscaled.service" ];
    wants = [ "network-online.target" ];
    path = [ pkgs.openssh pkgs.rsync ];
    serviceConfig = { Type = "oneshot"; UMask = "0077"; TimeoutStartSec = "10min"; };
    script = ''
      export RSYNC_RSH="ssh -l wyli -i /home/wyli/.ssh/warden_fleet_ed25519 -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=10"
      ssh -l wyli -i /home/wyli/.ssh/warden_fleet_ed25519 -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=10 scout-darwin \
        'python3 ~/research/homelab/config/modules/sqlite-snapshot.py file ~/.t3/userdata/statev2.sqlite ~/.t3/backup/statev2.sqlite'
      rsync -a --delete --exclude='/logs/' --exclude='/server-browser/' \
        --exclude='*.sqlite*' --exclude='/server-runtime.json' --exclude='/provider-processes/' \
        --exclude='/usage-*.json' \
        scout-darwin:.t3/userdata/ /var/backup/scout/userdata/
      rsync -a scout-darwin:.t3/backup/statev2.sqlite /var/backup/scout/statev2.sqlite
      rsync -a scout-darwin:.t3/service.env /var/backup/scout/service.env
      rsync -a scout-darwin:Library/LaunchAgents/com.t3tools.t3code.service.plist \
        /var/backup/scout/t3-launch-agent.plist
      date -u +%FT%TZ > /var/backup/scout/last-success
    '';
  };
  systemd.timers.scout-state-backup = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnCalendar = "*-*-* 03:00:00 Asia/Hong_Kong"; Persistent = true; };
  };
}
