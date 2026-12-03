# modules/vaultwarden.nix — self-hosted Bitwarden-compatible password manager.
#
# Loopback only (127.0.0.1:8222); the host declares the Caddy vhost. Tailnet
# is the trust boundary — the vhost is additionally pinned to the tailnet /
# loopback ranges, so nothing outside the tailnet can reach it even though
# :443 is open on every interface of warden.
#
# Admin UI stays DISABLED (no ADMIN_TOKEN anywhere): the admin page is the
# only surface that can invite users or read/modify the DB, and it is not
# needed for a single-user instance. The first account is created during a
# short signup window that is closed immediately afterwards.
#
# Bootstrap (see OPERATIONS.md):
#   1. deploy with services.vaultwarden-bootstrap.enable = true
#   2. open https://vault.ts.wyli.tech over the tailnet, create the account,
#      enable 2FA in the web vault
#   3. set the option back to false, rebuild → /identity/accounts/register*
#      and /api/accounts/register* answer "Registration not allowed"
#      (SIGNUPS_ALLOWED=false). Keep it false: invites are off too (no SMTP).
#
# Backups: NOT services.vaultwarden.backupDir. The nixpkgs helper copies the
# live data dir non-atomically, which can hand borg a half-written DB if a
# dump and a backup overlap (e.g. both persistent timers firing after
# downtime). Instead vaultwarden-dump.service writes a consistent snapshot:
# `sqlite3 .backup` into a temp file, atomic rename, then an rsync of the
# immutable attachments/rsa key/config. Borg then archives
# /var/backup/vaultwarden — never the live SQLite + WAL.
{ config, lib, pkgs, ... }:

let
  cfg = config.services.vaultwarden-bootstrap;
  dataDir = "/var/lib/vaultwarden";
  dumpDir = "/var/backup/vaultwarden";
in
{
  options.services.vaultwarden-bootstrap = {
    enable = lib.mkEnableOption "temporary open signup window (first account only)";
  };

  config = lib.mkMerge [
    {
      services.vaultwarden = {
        enable = true;
        dbBackend = "sqlite_system";
        # DOMAIN = https://<domain>; clients store this as the server URL.
        domain = "vault.ts.wyli.tech";
        # No backupDir: vaultwarden-dump.service below owns the consistent
        # snapshot, and the nixpkgs helper's non-atomic copy is what we avoid.
        config = {
          ROCKET_ADDRESS = "127.0.0.1";
          ROCKET_PORT = 8222;
          ROCKET_LOG = "critical";
          WEB_VAULT_ENABLED = true;
          # live sync between open clients (web vault + apps). Off by default
          # in 1.37; caddy upgrades ws natively, so no extra vhost directive.
          ENABLE_WEBSOCKET = true;
          # signups: open only during the bootstrap window; off otherwise —
          # this is the app-level control, independent of the Caddy guard.
          SIGNUPS_ALLOWED = cfg.enable;
          # no SMTP → invitations and email flows would only fail silently
          INVITATIONS_ALLOWED = false;
          # no Bitwarden push relay: mobile clients poll instead of get
          # push notifications. Declared so the intent is in config, not a
          # default that may flip upstream.
          PUSH_ENABLED = false;
          # no email, so emergency access is unreachable
          EMERGENCY_ACCESS_ALLOWED = false;
          # real client IPs in logs/ratelimits instead of 127.0.0.1: caddy
          # is the only peer, and it sets X-Real-IP.
          IP_HEADER = "X-Real-IP";
          IP_HEADER_TRUSTED_PROXIES = "127.0.0.1/32,::1/128";
        };
        # NO environmentFile / NO ADMIN_TOKEN on purpose: admin stays off and
        # the unit must not depend on a host file that may not exist yet.
      };
    }

    # Consistent full-data snapshot for borg (db + attachments + sends +
    # rsa_key* + config.json). The 03:40 Asia/Hong_Kong timer is the normal
    # path; each borg job also starts this unit in its preHook, so a reboot
    # that makes the persistent timers all fire at once still archives a dump
    # taken by that same run. systemd never runs two instances of a oneshot
    # unit concurrently, so the concurrent preHooks just wait on each other,
    # and the atomic rename below means a reader sees the old or the new
    # db.sqlite3 — never a torn one.
    {
      systemd.services.vaultwarden-dump = {
        description = "Vaultwarden consistent snapshot for backups";
        after = [ "vaultwarden.service" ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          User = "vaultwarden";
          Group = "vaultwarden";
          ProtectSystem = "strict";
          PrivateTmp = true;
          ReadWritePaths = [ dumpDir ];
        };
        script = ''
          set -euo pipefail
          src=${dataDir}
          dst=${dumpDir}
          # First boot: no DB until vaultwarden has started once. Not an error.
          if [ ! -f "$src/db.sqlite3" ]; then
            echo "vaultwarden-dump: no database yet, skipping"
            exit 0
          fi
          install -d -m 0700 "$dst"
          # Consistent copy while vaultwarden keeps writing (sqlite backup API),
          # then an atomic rename: readers see the old or the new file, never a
          # torn one.
          ${pkgs.sqlite}/bin/sqlite3 "$src/db.sqlite3" ".backup '$dst/db.sqlite3.tmp'"
          mv -f "$dst/db.sqlite3.tmp" "$dst/db.sqlite3"
          # Everything else is immutable once written (attachments are
          # uuid-named, rsa_key/config only change on first start), so a
          # mirror is safe. --delete (not --delete-excluded) keeps db.sqlite3.
          ${pkgs.rsync}/bin/rsync -a --delete \
            --exclude 'db.sqlite3' --exclude 'db.sqlite3-*' \
            "$src/" "$dst/"
        '';
      };

      systemd.timers.vaultwarden-dump = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "*-*-* 03:40:00 Asia/Hong_Kong";
          Persistent = true;
        };
      };

      systemd.tmpfiles.rules = [ "d ${dumpDir} 0700 vaultwarden vaultwarden -" ];
    }
  ];
}
