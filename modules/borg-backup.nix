# Daily encrypted off-box backup to eez157 (lab-nixos features/backup-target.nix).
# Client-side borg encryption (repokey-blake2): eez157 only stores ciphertext.
# Hosts set services.homelabBackup.{enable,paths,exclude,preHook}. Warden does
# not use it: it defines its own tiered jobs (critical/media) in
# hosts/warden/default.nix to keep media on a weekly retention of its own.
#
# Per-host bring-up (one time; keys/passphrase are NOT in git):
#   /etc/nix/borg-eez157_ed25519      ssh key; .pub is pasted into lab-nixos
#                                     features/backup-target.nix (clientKeys.<repo>)
#   /etc/nix/borg-passphrase          repo passphrase (root 0400). Keep an
#                                     out-of-band copy: without it nothing restores.
#   borg init --encryption=repokey-blake2 \
#     ssh://borg@eez157.ece.ust.hk/home/backup/<repo>   (run once as root with
#     BORG_PASSCOMMAND="cat /etc/nix/borg-passphrase" and
#     BORG_RSH="ssh -i /etc/nix/borg-eez157_ed25519")
# Restore: borg list / borg extract with the same env vars.
{ config, lib, pkgs, ... }:

let
  cfg = config.services.homelabBackup;
in
{
  options.services.homelabBackup = {
    enable = lib.mkEnableOption "daily encrypted borg backup to eez157";
    repo = lib.mkOption {
      type = lib.types.str;
      description = "Repo dir name on eez157 (/home/backup/<repo>); must match lab-nixos clientKeys.";
    };
    paths = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; };
    exclude = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; };
    preHook = lib.mkOption { type = lib.types.lines; default = ""; };
  };

  config = lib.mkIf cfg.enable {
    services.borgbackup.jobs.eez157 = {
      repo = "borg@eez157.ece.ust.hk:/home/backup/${cfg.repo}";
      inherit (cfg) paths exclude;
      encryption = {
        mode = "repokey-blake2";
        passCommand = "cat /etc/nix/borg-passphrase";
      };
      environment.BORG_RSH = "ssh -i /etc/nix/borg-eez157_ed25519 -o StrictHostKeyChecking=accept-new";
      compression = "auto,zstd";
      startAt = "*-*-* 04:00:00 Asia/Hong_Kong"; # daily, off-hours (slow home upload); hosts run UTC
      persistentTimer = true;
      preHook = cfg.preHook;
      prune.keep = {
        daily = 7;
        weekly = 4;
        monthly = 6;
      };
      # Don't die on files vanishing mid-read (warnings exit 1).
      failOnWarnings = false;
    };
  };
}
