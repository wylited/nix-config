# Isolated userspace tailscaled instance + codex-vpn wrapper.
#
# Runs a second tailscaled in --tun=userspace-networking mode with its own
# state/socket so it cannot touch the host's routing table, DNS, or primary
# tailscaled.service. Exposes local SOCKS5 (:1055) and HTTP (:1056) proxies
# for codex-vpn to upstream through a Tailscale Mullvad exit node.
{ pkgs, ... }:

let
  # Desktop SSH and web/mobile access use ONE environment and history. An
  # existing SSH server is handed over only when every turn has finished.
  t3serverRun = pkgs.writeShellScriptBin "t3server-run" ''
    exec ${pkgs.python3}/bin/python3 ${./t3-server-supervisor.py} /home/wyli/.bun/bin/t3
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
    pkgs.qrencode
  ];

  # Allow prebuilt dynamically linked binaries (t3server / T3 SSH runtime) to run on NixOS.
  programs.nix-ld.enable = true;
  # The downloaded T3 browser is an upstream Chromium binary. Make its
  # dependencies available through the stable nix-ld library path.
  programs.nix-ld.libraries = with pkgs; [
    glib nspr nss at-spi2-core dbus libgbm expat libxkbcommon systemd alsa-lib
    libx11 libxcomposite libxdamage libxext libxfixes libxrandr libxcb
  ];
  fonts.fontconfig.enable = true;
  fonts.packages = with pkgs; [ liberation_ttf noto-fonts-color-emoji ];

  # T3 runs as a headless service, so logind cannot ask an interactive
  # desktop agent before blocking sleep during an active turn.
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (subject.user === "wyli" &&
          (action.id === "org.freedesktop.login1.inhibit-block-sleep" ||
           action.id === "org.freedesktop.login1.inhibit-block-idle")) {
        return polkit.Result.YES;
      }
    });
  '';

  systemd.services.t3server = {
    description = "T3 Code server (t3server)";
    # A routine Nix switch should not interrupt agents. Restart explicitly
    # after installing a nightly or changing the server launch settings.
    restartIfChanged = false;
    after = [ "network-online.target" "tailscaled.service" "tailscaled-codex.service" "user@1000.service" ];
    wants = [ "network-online.target" "tailscaled.service" "tailscaled-codex.service" "user@1000.service" ];
    wantedBy = [ "multi-user.target" ];
    # Never spin forever on a permanent failure (ownership conflict, bad config).
    startLimitIntervalSec = 300;
    startLimitBurst = 5;

    serviceConfig = {
      User = "wyli";
      Group = "users";
      WorkingDirectory = "/home/wyli";
      Environment = [
        "HOME=/home/wyli"
        # Service-spawned agent shells get no session bus or runtime dir from
        # pam_systemd, so point them at the lingering user runtime dir. The
        # per-user ssh-agent lives there (modules/ssh-agent.nix), which lets
        # agents (git-over-ssh, fleet-deploy) reuse keys without re-reading them.
        "XDG_RUNTIME_DIR=/run/user/1000"
        "SSH_AUTH_SOCK=/run/user/1000/ssh-agent"
        # ~/.local/bin first: pi is the ONLY agent binary there (user-managed
        # npm install, `pi update self`; all state in ~/.pi/agent). Nix installs
        # no pi, so there is no second copy to shadow it. Agents T3 spawns
        # resolve it from this PATH, so a bare `pi` provider config works.
        "PATH=/home/wyli/.local/bin:/run/current-system/sw/bin:/home/wyli/.nix-profile/bin:/home/wyli/.bun/bin:/usr/bin:/bin"
      ];
      ExecStart = "${t3serverRun}/bin/t3server-run";
      Restart = "on-failure";
      RestartSec = "10s";
    };
  };
}
