# Isolated userspace tailscaled instance + codex-vpn wrapper.
#
# Runs a second tailscaled in --tun=userspace-networking mode with its own
# state/socket so it cannot touch the host's routing table, DNS, or primary
# tailscaled.service. Exposes local SOCKS5 (:1055) and HTTP (:1056) proxies
# for codex-vpn to upstream through a Tailscale Mullvad exit node.
{ pkgs, ... }:

let
  tailscale-codex = pkgs.writeShellScriptBin "tailscale-codex" ''
    exec ${pkgs.tailscale}/bin/tailscale \
      --socket=/run/tailscale-codex/tailscaled.sock \
      "$@"
  '';

  codex-vpn = pkgs.writeShellScriptBin "codex-vpn" ''
    export HTTP_PROXY="http://127.0.0.1:1056"
    export HTTPS_PROXY="http://127.0.0.1:1056"
    export ALL_PROXY="socks5h://127.0.0.1:1055"
    export NO_PROXY="localhost,127.0.0.1,::1"
    if [ -x /home/wyli/.bun/bin/codex ]; then
      exec /home/wyli/.bun/bin/codex "$@"
    fi
    exec ${pkgs.codex}/bin/codex "$@"
  '';
in
{
  systemd.services.tailscaled-codex = {
    description = "Isolated userspace Tailscale daemon for codex-vpn";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];

    serviceConfig = {
      ExecStart = builtins.concatStringsSep " " [
        "${pkgs.tailscale}/bin/tailscaled"
        "--tun=userspace-networking"
        "--state=/var/lib/tailscale-codex/tailscaled.state"
        "--socket=/run/tailscale-codex/tailscaled.sock"
        "--socks5-server=0.0.0.0:1055"
        "--outbound-http-proxy-listen=0.0.0.0:1056"
      ];
      StateDirectory = "tailscale-codex";
      RuntimeDirectory = "tailscale-codex";
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };

  environment.systemPackages = [
    codex-vpn
    tailscale-codex
  ];

  # Allow prebuilt dynamically linked binaries (t3server / T3 SSH runtime) to run on NixOS.
  programs.nix-ld.enable = true;

  systemd.services.t3server = {
    description = "T3 Code server (t3server)";
    after = [ "network-online.target" "tailscaled-codex.service" ];
    wants = [ "network-online.target" "tailscaled-codex.service" ];
    wantedBy = [ "multi-user.target" ];

    serviceConfig = {
      User = "wyli";
      Group = "users";
      WorkingDirectory = "/home/wyli";
      EnvironmentFile = "-/etc/nix/ai-env";
      Environment = [
        "HOME=/home/wyli"
        "PATH=/run/current-system/sw/bin:/home/wyli/.nix-profile/bin:/usr/bin:/bin"
      ];
      ExecStart = "${pkgs.bun}/bin/bunx t3@nightly serve --host 0.0.0.0 --port 3773";
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };
}
