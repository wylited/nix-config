# modules/devlanes.nix — plan 12 §4 lane A: shared dev deps for work projects.
#
# One PostgreSQL cluster, databases + role for `wyli`.
# Mongo stays in docker inside each project's compose.
{ config, lib, pkgs, ... }:
{
  services.postgresql = {
    enable = true;
    ensureDatabases = [ "ms_dev" "procurement" ];
    ensureUsers = [ { name = "wyli"; } ];
    # mkDefault: warden's cluster is shared with immich — the host file owns
    # the real sizing (hosts/warden/default.nix).
    settings.shared_buffers = lib.mkDefault "256MB";
  };

  # hard ceiling for the one active lane's native services (PLAN §11)
  systemd.slices."dev-lane" = {
    sliceConfig = {
      MemoryHigh = "3G";
      MemoryMax = "4G";
    };
  };

  environment.systemPackages = with pkgs; [
    postgresql  # psql for lane debugging
  ];
}
