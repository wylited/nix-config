# Client for the ECE Makerspace lab binary cache (https://attic.ecemaker.space/maker).
#
# The push token lives OUTSIDE the repo at /etc/nix/attic-token.txt (0600).
# The activation script reads the token at switch time so only the path
# (never the value) enters the Nix store, keeping flake evaluation pure.
{
  pkgs,
  ...
}:
let
  endpoint = "https://attic.ecemaker.space";
  cacheName = "maker";
  tokenPath = "/etc/nix/attic-token.txt";
in
{
  users.groups.attic-push = { };

  # Written at activation from the host-side token, never from a store path:
  # the file text would otherwise be baked into a world-readable derivation.
  system.activationScripts.attic-config = {
    # After `etc`: that stage removes the obsolete environment.etc files,
    # and running before it would leave the credentials deleted.
    deps = [ "users" "etc" ];
    text = ''
      if [ -r ${tokenPath} ]; then
        token="$(cat ${tokenPath})"
        install -d -m 0755 /etc/attic
        rm -f /etc/attic/config.toml /etc/nix/netrc
        cat > /etc/attic/config.toml <<EOF
      default-server = "attic"

      [servers.attic]
      endpoint = "${endpoint}"
      token = "$token"
      EOF
        chown root:attic-push /etc/attic/config.toml
        chmod 0640 /etc/attic/config.toml

        printf 'machine attic.ecemaker.space login attic password %s\n' "$token" \
          > /etc/nix/netrc
        chown root:root /etc/nix/netrc
        chmod 0600 /etc/nix/netrc
        unset token
      fi
    '';
  };

  nix.settings = {
    substituters = [
      "${endpoint}/${cacheName}"
      "https://cache.nixos.org/"
    ];
    trusted-public-keys = [
      "maker:L6hBPi59/8dc+u90+GtX922PftxOh9ElwOpkS9cB2n0="
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
    ];
    netrc-file = "/etc/nix/netrc";
    builders-use-substitutes = true;
    connect-timeout = 10;
    stalled-download-timeout = 10;
  };

  environment.systemPackages = [ pkgs.attic-client ];

  # Pushes every path that enters the local store; paths already in the cache
  # are skipped, so a machine that mostly substitutes re-uploads ~nothing.
  systemd.services.attic-watch-store = {
    description = "Attic store watcher: push new store paths to ${cacheName}";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    unitConfig.ConditionPathExists = tokenPath;
    serviceConfig = {
      ExecStart = "${pkgs.attic-client}/bin/attic watch-store attic:${cacheName}";
      Environment = "XDG_CONFIG_HOME=/etc";
      Restart = "on-failure";
      RestartSec = 10;
      DynamicUser = true;
      SupplementaryGroups = [ "attic-push" ];
      NoNewPrivileges = true;
      PrivateTmp = true;
    };
  };
}
