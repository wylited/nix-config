# Record successful Borg completions and report stale backups without network IO.
{ config, lib, pkgs, ... }:
let
  jobs = config.services.borgbackup.jobs;
  stateDir = "/var/lib/homelab-backup";
  report = pkgs.writeShellScriptBin "fleet-backup-status" ''
    result=0
    now=$(${pkgs.coreutils}/bin/date +%s)
    ${lib.concatStringsSep "\n" (lib.mapAttrsToList (name: job: ''
      file=${stateDir}/${name}.success
      limit=${if name == "media" then "777600" else "129600"}
      if [ ! -r "$file" ]; then
        echo "MISSING  ${name}: no successful run recorded since monitoring was installed"
        result=1
      else
        completed=$(cat "$file")
        age=$((now - completed))
        if [ "$age" -gt "$limit" ]; then
          echo "STALE    ${name}: last success $((age / 3600)) hours ago"
          result=1
        else
          echo "OK       ${name}: last success $((age / 3600)) hours ago"
        fi
      fi
      ${config.systemd.package}/bin/systemctl show borgbackup-job-${name}.service --property=ActiveState --property=Result --value | tr '\n' ' '
      echo
      if ${config.systemd.package}/bin/systemctl is-failed --quiet borgbackup-job-${name}.service; then result=1; fi
    '') jobs)}
    exit "$result"
  '';
in
{
  environment.systemPackages = [ report ];
  systemd.tmpfiles.rules = [ "d ${stateDir} 0755 root root -" ];
  systemd.services = lib.mapAttrs' (name: job:
    lib.nameValuePair "borgbackup-job-${name}" {
      # A configuration switch must not discard an archive still uploading.
      restartIfChanged = false;
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        Type = "oneshot";
        TimeoutStartSec = "infinity";
        ReadWritePaths = [ stateDir ];
        ExecStartPost = pkgs.writeShellScript "record-backup-${name}" ''
          umask 022
          ${pkgs.coreutils}/bin/date +%s > ${stateDir}/${name}.success
        '';
      };
    }
  ) jobs;
}
