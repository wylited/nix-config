# Isolated userspace tailscaled instance + codex-vpn wrapper.
#
# Runs a second tailscaled in --tun=userspace-networking mode with its own
# state/socket so it cannot touch the host's routing table, DNS, or primary
# tailscaled.service. Exposes local SOCKS5 (:1055) and HTTP (:1056) proxies
# for codex-vpn to upstream through a Tailscale Mullvad exit node.
{ pkgs, ... }:

let
  # t3server keeps its OWN T3 home (.t3-web) and port (3774): T3 Desktop's
  # "SSH linked environment" spawns `t3 serve --base-dir ~/.t3` on :3773 here,
  # and two servers cannot own the same userdata dir (ServerAlreadyRunningError,
  # exit 78/CONFIG). The web UI reaches its backend through Tailscale Serve
  # (native HTTPS + correct WS Origin), not the Caddy vhost.
  #
  # Serve port MUST be 8443, not 443: tailscaled intercepts :443 on the tailnet
  # interface for "serve", which would swallow every *.ts.wyli.tech request
  # before caddy sees it (browser gets a TLS alert, caddy logs nothing).
  t3serverRun = pkgs.writeShellScriptBin "t3server-run" ''
    args=(serve --mode web --host 127.0.0.1 --port 3774 \
      --base-dir /home/wyli/.t3-web --tailscale-serve --tailscale-serve-port 8443 --no-browser)
    # Prefer the pre-installed CLI: `bunx t3@nightly` re-resolves npm on every
    # start, which a crash loop turns into registry hammering.
    if [ -x /home/wyli/.bun/bin/t3 ]; then
      exec /home/wyli/.bun/bin/t3 "''${args[@]}"
    fi
    exec ${pkgs.bun}/bin/bunx t3@nightly "''${args[@]}"
  '';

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
    # Never spin forever on a permanent failure (ownership conflict, bad config).
    startLimitIntervalSec = 300;
    startLimitBurst = 5;

    serviceConfig = {
      User = "wyli";
      Group = "users";
      WorkingDirectory = "/home/wyli";
      EnvironmentFile = "-/etc/nix/ai-env";
      Environment = [
        "HOME=/home/wyli"
        "PATH=/run/current-system/sw/bin:/home/wyli/.nix-profile/bin:/home/wyli/.bun/bin:/usr/bin:/bin"
      ];
      ExecStart = "${t3serverRun}/bin/t3server-run";
      Restart = "on-failure";
      RestartSec = "10s";
    };
  };
}
