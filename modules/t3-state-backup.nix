{ pkgs, ... }:
{
  systemd.tmpfiles.rules = [
    "d /var/backup/t3 0700 root root -"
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
}
