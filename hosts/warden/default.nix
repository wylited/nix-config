# warden-nixos — the 5800H/16GB/1TB homeserver.
# Runs immich + radicale/calino + sure + anki + caddy ingress + dev dockerd.
{ config, lib, pkgs, inputs, ... }:

let
  # Shared settings for warden's borg jobs on the eez157 repo (see the jobs
  # block below for the two retention tiers).
  eez157Repo = {
    repo = "borg@eez157.ece.ust.hk:/home/backup/warden";
    encryption = {
      mode = "repokey-blake2";
      passCommand = "cat /etc/nix/borg-passphrase";
    };
    environment.BORG_RSH =
      "ssh -i /etc/nix/borg-eez157_ed25519 -o StrictHostKeyChecking=accept-new";
    persistentTimer = true;
    doInit = false;          # repo exists; skip the `borg list` probe over the WAN
    failOnWarnings = false;  # files vanishing mid-read exit 1
    extraArgs = [ "--lock-wait" "3600" ];  # borg's own default is 1 s
  };
in
{
  imports = [
    ./hardware-configuration.nix
    inputs.nixos-hardware.nixosModules.common-cpu-amd
    ../../modules/lab-cache.nix # makerspace attic cache (pull + push)
    ../../modules/ingress.nix   # caddy + *.ts.wyli.tech wildcard (deSEC DNS-01)
    ../../modules/immich.nix    # plan 12 §2 — native immich + VAAPI + native ML
    ../../modules/devlanes.nix  # plan 12 §4 — dev-test lane deps + slice
    ../../modules/git.nix       # system git identity (/etc/gitconfig) — commits link to wylited
    ../../modules/sure.nix      # sure.ts.wyli.tech — personal finance (vendored compose behind caddy)
    ../../modules/hardening.nix # fleet baseline: key-only sshd + journald caps
    ../../modules/ssh-fleet.nix # canonical wylited SSH key + fleet host keys
    ../../modules/dev-env.nix   # shared dev CLI tools + fish/zoxide/direnv
    ../../modules/ssh-agent.nix # persistent per-user ssh-agent (linger + systemd user unit)
    ../../modules/server-power.nix # never sleep / lid-safe, AC+battery breadcrumbs
    ../../modules/warden-power.nix # quiet profile, EPP/min-freq, radios off, SMU envelope
    ../../modules/resilience.nix  # panic=reboot, TCO watchdog, restart without limit, net recovery, heartbeat
    ../../modules/codex-vpn.nix # isolated userspace tailscaled + codex-vpn wrapper
    ../../modules/backup-status.nix
    ../../modules/t3-state-backup.nix
  ];

  # caddy terminates the services that run here (custom vhosts live below):
  # t3server is NOT proxied by caddy: it serves its own HTTPS through Tailscale
  # Serve (https://warden-nixos.story-tiaki.ts.net), which keeps the WebSocket
  # Origin check honest instead of rewriting headers at the edge.
  wyli.ingress.routes = {
    "immich.ts.wyli.tech" = 2283;
  };
  services.caddy.virtualHosts = {
    "https://t3.ts.wyli.tech" = {
      useACMEHost = "ts.wyli.tech";
      extraConfig = ''
        @not_tailnet not remote_ip 100.64.0.0/10 127.0.0.1/32 ::1/128
        respond @not_tailnet 404
        reverse_proxy 127.0.0.1:3773
      '';
    };
    "https://t3-scout.ts.wyli.tech" = {
      useACMEHost = "ts.wyli.tech";
      extraConfig = ''
        @not_tailnet not remote_ip 100.64.0.0/10 127.0.0.1/32 ::1/128
        respond @not_tailnet 404
        reverse_proxy 100.88.49.92:3773
      '';
    };
    # A stable LAN/tailnet route during the SSH-server handover. Native T3
    # clients may use HTTP on a private network. Browsers use HTTPS above.
    "http://:3775".extraConfig = ''
      @not_private not remote_ip 100.64.0.0/10 192.168.0.0/24 fc00::/7 fe80::/10 127.0.0.1/32 ::1/128
      respond @not_private 404
      reverse_proxy 127.0.0.1:3773
    '';
    # sure.ts.wyli.tech: single-user instance (wyli only). The registration
    # surface is closed at the edge — sign-up and the password/confirmation/
    # unlock flows (dead weight: no SMTP) get a bare 404; only sign-in, the
    # app itself, and /register (OAuth dynamic client registration — that is
    # how MCP clients enroll, NOT user signup) remain reachable. App-level
    # invite-only stays on as defense in depth (Setting.require_invite_for_signup).
    "https://sure.ts.wyli.tech" = {
      useACMEHost = "ts.wyli.tech";
      extraConfig = ''
        @not_tailnet not remote_ip 100.64.0.0/10 127.0.0.1/32 ::1/128
        respond @not_tailnet 404
        @signup path /users/sign_up /users/sign_up/* /users/password /users/password/* /users/confirmation /users/confirmation/* /users/unlock /users/unlock/*
        respond @signup 404
        reverse_proxy 127.0.0.1:3000
      '';
    };

    # mail.ts.wyli.tech: no mail service — carries only the /inbox pass-through
    # proxy to Z.ai's zcode Anthropic endpoint (tailnet-only; the wildcard
    # cert covers it). Pure path rewrite: the client brings its own
    # credentials and body; caddy just rewrites /inbox/* onto the upstream
    # base path and fixes the Host/SNI.
    "https://mail.ts.wyli.tech" = {
      useACMEHost = "ts.wyli.tech";
      extraConfig = ''
        @not_tailnet not remote_ip 100.64.0.0/10 127.0.0.1/32 ::1/128
        respond @not_tailnet 404
        redir /inbox /inbox/ 308
        handle_path /inbox/* {
          rewrite * /api/v1/ultra-zai/anthropic{path}
          reverse_proxy https://zcode.z.ai {
            header_up Host zcode.z.ai
          }
        }
      '';
    };
  };

  # sure — personal finance (modules/sure.nix, vendored compose behind caddy).
  # Secrets: /var/lib/sure/sure.env (root 0600).
  services.sure.enable = true;

  # ================= boot / basics =================
  boot.loader.systemd-boot.enable = true;          # same layout the Arch install used (kept across the NixOS reinstall)
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.systemd-boot.configurationLimit = 5; # /boot is only 1 GiB

  networking.hostName = "warden-nixos";   # matches the tailnet node name (renamed from warden-arch, user pref 2026-11-16)
  networking.networkmanager.enable = true;
  services.avahi = {
    enable = true;
    openFirewall = true;
    nssmdns4 = true;
    settings = {
      server.allow-interfaces = [ "enp4s0f3u1" ];
      publish = { disable-publishing = false; publish-addresses = true; };
    };
  };
  networking.firewall = {
    enable = true;
    trustedInterfaces = [ "tailscale0" ];          # tailnet traffic unfiltered
    allowedTCPPorts = [ 22 ];                      # ssh (caddy :443 & immich :2283 open in their modules)
    interfaces.enp4s0f3u1.allowedTCPPorts = [ 3773 3775 ];
    # immich-server opens a second HTTP listener on 0.0.0.0:<ephemeral>
    # (404s everything, appears in no config). It moved 38413 -> 34289 in
    # immich 3.4.1, so list both and re-check after every upgrade. ts-input
    # ACCEPTs tailnet traffic before nixos-fw, so the only place to catch it is
    # INPUT before ts-input. Loopback stays allowed.
    extraCommands = ''
      iptables -I INPUT 1 -p tcp -m multiport --dports 38413,34289 ! -i lo -j DROP
    '';
    extraStopCommands = ''
      iptables -D INPUT -p tcp -m multiport --dports 38413,34289 ! -i lo -j DROP || true
    '';
  };

  # A CTF session left a public Tailscale Funnel (tcp :10000 -> netcat on
  # 127.0.0.1:4444) live for 8 days; funnel state lives on the control plane,
  # not in nix, so a reboot never cleared it. Public ingress is an opt-in,
  # per-session act — this resets any leftover config at boot.
  systemd.services.tailnet-funnel-guard = {
    description = "reset leftover Tailscale Funnel config (no persistent public ingress)";
    wantedBy = [ "multi-user.target" ];
    after = [ "tailscaled.service" ];
    wants = [ "tailscaled.service" ];
    serviceConfig.Type = "oneshot";
    script = ''
      if ${pkgs.tailscale}/bin/tailscale funnel status 2>/dev/null | grep -q 'Funnel on'; then
        ${pkgs.tailscale}/bin/tailscale funnel reset
      fi
    '';
  };

  # No disk-health coverage existed: the 1 TB btrfs disk was never scrubbed
  # (no stats) and smartd was not running.
  services.smartd.enable = true;
  services.btrfs.autoScrub = {
    enable = true;
    interval = "monthly";
    fileSystems = [ "/" ];
  };

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  # dsh (the harness) installs its own software: `nix profile install nixpkgs#<pkg>` as the dsh user.
  # 2026-11-18: REMOVED — trusted-users lets that unauthenticated web agent
  # add store paths as root (arbitrary code as root via the daemon). It keeps
  # the system toolchain from /run/current-system/sw/bin instead.
  nix.settings.trusted-users = [ "root" "@wheel" ];
  # plan 01/03 hygiene — the Mac's 103 generations are the cautionary tale:
  nix.gc = { automatic = true; dates = "weekly"; options = "--delete-older-than 30d"; };
  nix.settings.auto-optimise-store = true;

  # ================= build & store on the lab builder ==========================
  # Whole-world x86-64-v3 is OFF: eez156 (Ivy Bridge Xeon, pre-AVX2) would have
  # to execute a v3-tainted toolchain — SIGILL. Baseline userland + zen kernel
  # + scx ships and substitutes from the lab attic. Revisit v3 later as a
  # targeted leaf-package overlay, or whole-world once an AVX2+ builder exists
  # (any Haswell+/Ryzen/x86 VPS via a second nix.buildMachines entry) — or let
  # warden itself (5800H has AVX2) build the v3 delta after the reflash.

  nix.distributedBuilds = true;
  nix.buildMachines = [
    {
      hostName = "ssh.ecemaker.space";
      sshUser = "ecemakers";
      protocol = "ssh-ng";
      systems = [ "x86_64-linux" ];
      supportedFeatures = [ "kvm" "big-parallel" "benchmark" "nixos-test" ];
      speedFactor = 4;
      # No `mandatory` in this nixpkgs — default Nix behavior already falls
      # back to local builds when the builder is unreachable.
      # Generate key at install: ssh-keygen -f /etc/nix/ecemaker_build_ed25519,
      # then append the pubkey to ecemakers@eez156:~/.ssh/authorized_keys.
      sshKey = "/etc/nix/ecemaker_build_ed25519";
    }
  ];

  # ================= tailscale (exit node; identity via state copy) =================
  services.tailscale = {
    enable = true;
    openFirewall = true;
    useRoutingFeatures = "server";   # exit node / subnet router
    # Fresh identity: the state copy died with the Arch wipe — after first
    # boot run `sudo tailscale up --advertise-exit-node` and re-auth via browser.
  };

  services.openssh = {
    enable = true;
    # baseline (PasswordAuthentication/KbdInteractiveAuthentication false,
    # PermitRootLogin prohibit-password) lives in modules/hardening.nix
    # host keys copied from Arch /etc/ssh/ssh_host_* at install to keep identity
  };
  # headless bring-up parity with artificer: no password exists at first boot,
  # so sudo must not ask (ssh stays key-only).
  security.sudo.wheelNeedsPassword = false;

  # ================= docker (sure + dev dockerd) =================
  virtualisation.docker = {
    enable = true;
    liveRestore = true;
    autoPrune = {
      enable = true;
      dates = "weekly";
      flags = [ "--filter" "until=336h" ];
    };
    daemon.settings = {
      log-driver = "json-file";
      log-opts = {
        max-size = "10m";
        max-file = "3";
      };
    };
  };
  environment.systemPackages = with pkgs; [
    inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex  # on ssh PATH, not just ~/.nix-profile
    pnpm
    docker-compose
    tailscale
    btrfs-progs
    ryzenadj
  ];
  # ================= dev docker daemon =================
  # dockerd is the dev server: use it from the Mac over SSH — no extra ports,
  # no TLS setup, SSH keys are the auth. On the Mac:
  #   docker context create warden --docker "host=ssh://wyli@warden"
  #   docker --context warden ps
  # (wyli is in the docker group; treat warden's docker as semi-production —
  # it shares the box with immich and sure.)

  # arm64 on demand: builds artificer-nixos's sd-image locally + arm64 docker
  # images via qemu (plan 12 §9). Emulated = slow, fine for images/closures.
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  # ================= services =================
  # Shared PG cluster (immich + dev lanes, 15 GiB host). Mirrors immich's own
  # postgres tuning (base-images postgresql.ssd.conf) at this scale.
  services.postgresql.settings = {
    shared_buffers = "1GB";
    effective_cache_size = "6GB";    # planner hint only, no allocation
    work_mem = "8MB";                # ×~50 real conns stays well under budget
    max_wal_size = "5GB";            # fewer checkpoints during bulk imports
    random_page_cost = 1.2;          # NVMe (immich ssd.conf value)
    effective_io_concurrency = 200;  # NVMe (immich ssd.conf value)
  };
  services.postgresqlBackup.databases = [ "ms_dev" "procurement" ];

  services.tlp.enable = true;      # laptop power (Arch: tlp + tlp-pd + tlp-rdw)

  zramSwap.enable = true;          # Arch: zram-generator, 4G
  # pressure kills the fattest cgroup instead of kernel-OOM roulette
  # (PLAN §11 — every MemoryMax sits ABOVE real working set; caps below it
  # cause restart loops, the ms.api production lesson)
  systemd.oomd.enable = true;

  # ================= desktop responsiveness (omarchy-style) =====================
  # zen is binary-cached and sched_ext-capable. The CachyOS kernel (clang
  # ThinLTO, BORE) is an opt-in upgrade via github:xddxdd/nix-cachyos-kernel —
  # not in nixpkgs since Chaotic-Nyx archived (2025-12); the eez156 builder
  # makes its LTO cost a non-issue if benchmarks ever justify it.
  boot.kernelPackages = pkgs.linuxPackages_zen; # sched_ext-capable zen kernel
  services.scx-loader = {
    enable = true;                        # userspace sched_ext scheduler daemon
    config.default_sched = "scx_bpfland"; # interactive default; scx_lavd for gaming
  };
  boot.blacklistedKernelModules = [ "nouveau" ]; # dead RTX 3050 (PCIe 01:00.0) fails probe with -110
  boot.kernelParams = [ "zswap.enabled=0" ]; # zram + zswap would double-compress
  boot.initrd.kernelModules = [ "amdgpu" ];  # early KMS for the Cezanne iGPU
  # Arch firmware parity (amd-ucode + linux-firmware):
  hardware.cpu.amd.updateMicrocode = true;
  hardware.enableRedistributableFirmware = true;

  services.snapper = {
    snapshotInterval = "daily";
    cleanupInterval = "1d";
    configs = {
      root = {
        SUBVOLUME = "/";
        TIMELINE_CREATE = true;
        TIMELINE_CLEANUP = true;
        TIMELINE_LIMIT_HOURLY = "0";
        TIMELINE_LIMIT_DAILY = "7";
        TIMELINE_LIMIT_WEEKLY = "4";
        TIMELINE_LIMIT_MONTHLY = "3";
        TIMELINE_LIMIT_YEARLY = "0";
      };
      home = {
        SUBVOLUME = "/home";
        TIMELINE_CREATE = true;
        TIMELINE_CLEANUP = true;
        TIMELINE_LIMIT_HOURLY = "0";
        TIMELINE_LIMIT_DAILY = "7";
        TIMELINE_LIMIT_WEEKLY = "4";
        TIMELINE_LIMIT_MONTHLY = "3";
        TIMELINE_LIMIT_YEARLY = "0";
      };
    };
  };

  # ryzenadj — ported from Arch unit (values as of 2026-08-23; the ExecStart line
  # was truncated in recon — re-copy verbatim from
  # /etc/systemd/system/ryzenadj.service during install):
  systemd.services.ryzenadj = {
    description = "RyzenAdj Power Management";
    after = [ "multi-user.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    serviceConfig.ExecStart = ""
      + "${pkgs.ryzenadj}/bin/ryzenadj"
      + " --stapm-limit=30000 --fast-limit=30000 --slow-limit=30000"
      + " --tctl-temp=75 --vrm-current=4500";
    # TODO: append any further args from the Arch unit
  };

  # Replaces the Arch nightly-update.timer. DISABLED for now: it evals the
  # github tree, which lacks the gitignored attic token, so a 02:00 run would
  # silently strip the lab-cache wiring. Re-enable once the token is baked
  # into the public eval (or dropped) — until then rebuild from the local
  # checkout.
  # NOTE (verified 2026-10-25): a plain `--flake /home/wyli/Repos/nix-config`
  # is a git+file ref — flake.nix is then evaluated PURE, so
  # `builtins.pathExists "/etc/nix/attic-token.txt"` (lab-cache.nix) returns
  # false and the module silently no-ops — the rebuild produces the identical
  # generation. The working invocation evaluates the working tree impurely:
  #   sudo nixos-rebuild switch --flake "path:/home/wyli/Repos/nix-config#warden" --impure
  system.autoUpgrade = {
    enable = false;
    dates = "02:00";
    flake = "github:wylited/nix-config#warden";
    flags = [ "--commit-lock-file" ];
  };

  # ================= user =================
  users.users.wyli = {
    isNormalUser = true;
    # yescrypt hash at /etc/nix/warden-passwd (root:root 0600, NOT in git —
    # repo is public). Console/sudo login; sshd stays key-only.
    hashedPasswordFile = "/etc/nix/warden-passwd";
    uid = 1000;                                    # backup restore preserves ownership
    extraGroups = [ "wheel" "networkmanager" "docker" ];
    shell = pkgs.fish;
    linger = true;                                 # rex personal server survives logout
  };

  # home-manager wiring lives in flake.nix (shared home/wyli.nix)

  system.stateVersion = "26.05";                   # set at first install, then never touch

  # The borg jobs are sandboxed (ProtectSystem=strict): pre-create the sure
  # dump dir and let the critical job write it.
  systemd.tmpfiles.rules = [ "d /var/backup/sure 0700 root root -" ];

  # ================= off-box backup (encrypted, eez157) ======================
  # Two independently retained archive families in ONE repo: borg dedupes on
  # source chunks, so one repo never pays the slow WAN link twice, and explicit
  # per-tier `archiveBaseName` + `prune.prefix` keep each tier's prune away from
  # the other's archives (and from the aborted `warden-nixos-eez157-*` seed,
  # which matches neither prefix).
  #
  #   critical  daily 04:00 HKT        dumps, keys, app state, home
  #   media     weekly Sun 02:00 HKT   Immich originals (~50G), RPO <= 7 days
  #
  # The repo's exclusive lock serialises them: a run that starts while the other
  # one is active waits up to 1 h (`--lock-wait` in eez157Repo) and then fails;
  # the persistent timer retries it on its next elapse.
  services.borgbackup.jobs = {
    critical = eez157Repo // {
      archiveBaseName = "warden-nixos-critical";
      compression = "auto,zstd,9"; # small text-ish state: pay CPU, save bytes
      startAt = "*-*-* 04:00:00 Asia/Hong_Kong";
      paths = [
        "/var/backup/postgresql" # immich/ms_dev/procurement dumps (03:15)
        "/var/backup/sure" # sure pg_dump, refreshed in preHook
        "/var/lib/sure/sure.env" # sure encryption keys
        "/var/lib/sure/storage" # uploaded documents alongside the database dump
        "/var/backup/t3" # SQLite online backups of T3 history
        "/var/lib/tailscale"
        "/var/lib/tailscale-codex"
        "/var/lib/nixos"
        "/var/lib/acme"
        "/etc/nix" # tokens/passwords/ssh keys; repo is encrypted
        "/etc/ssh"
        "/home/wyli"
      ];
      exclude = [
        "/home/wyli/.cache"
        "/home/wyli/.local/share/pnpm"
        "/home/wyli/.local/share/containers"
        "/home/wyli/.bun"
        "/home/wyli/.t3/runtime"
        "/home/wyli/.t3/userdata/logs"
        "/home/wyli/.t3-web/userdata/logs"
        "/home/wyli/.npm"
        "/home/wyli/gpu-evidence-*"
        "/home/wyli/research/homelab/infra/gcp-ranger/.terraform"  # 125M provider cache, `terraform init` regenerates it
        "*/node_modules"
        "*/target"
        "*/result"
      ];
      readWritePaths = [ "/var/backup/sure" ]; # pre-created by tmpfiles above
      preHook = ''
        # Fresh dumps or no archive: the job script runs `set -e`, so any
        # failure here aborts before borg create (never archive stale data).
        ${config.systemd.package}/bin/systemctl start postgresqlBackup-immich.service postgresqlBackup-ms_dev.service postgresqlBackup-procurement.service t3-state-backup.service
        # Compose can be active while Postgres is still starting. Bound the
        # wait and fail the run if the database never becomes ready.
        ready=0
        for attempt in $(seq 1 30); do
          if ${pkgs.docker}/bin/docker exec sure-db-1 pg_isready -U sure_user -d sure_production >/dev/null 2>&1; then
            ready=1
            break
          fi
          sleep 2
        done
        [ "$ready" -eq 1 ] || { echo "Sure database was not ready within 60 seconds" >&2; exit 1; }
        ${pkgs.docker}/bin/docker exec sure-db-1 pg_dump -U sure_user -Fc sure_production \
          > /var/backup/sure/sure_production.dump.tmp
        mv /var/backup/sure/sure_production.dump.tmp /var/backup/sure/sure_production.dump
      '';
      # Prune also runs `borg compact`, which deletes chunks no archive
      # references. That is only safe once a `warden-nixos-media-*` archive
      # anchors the initial seed, which it now does; until then `keep = { }`
      # disabled prune + compact on purpose.
      prune = {
        prefix = "warden-nixos-critical-";
        keep = {
          daily = 7;
          weekly = 4;
          monthly = 6;
        };
      };
    };

    media = eez157Repo // {
      archiveBaseName = "warden-nixos-media";
      compression = "auto,zstd"; # originals: already incompressible
      startAt = "Sun 05:00:00 Asia/Hong_Kong"; # after 04:00 critical job so locks don't collide
      paths = [
        "/srv/immich/library" # originals (~50G); snapshots do not cover /srv
        "/srv/immich/upload"
        "/srv/immich/profile"
      ];
      prune = {
        prefix = "warden-nixos-media-";
        keep = {
          weekly = 4;
          monthly = 6;
        };
      };
    };
  };

  systemd.services.borgbackup-job-critical = {
    after = [ "sure.service" "postgresql.service" ];
    requires = [ "sure.service" "postgresql.service" ];
  };

  # Reap orphaned mongodb-memory-server dirs and sockets in /tmp daily so
  # crashed test runs cannot fill the NVMe before tmpfiles' 10d window.
  systemd.services.tmp-mongo-mem-cleanup = {
    description = "Clean stale orphaned /tmp/mongo-mem-* directories and sockets";
    serviceConfig = { Type = "oneshot"; };
    script = ''
      while IFS= read -r -d "" p; do
        if ! ${pkgs.psmisc}/bin/fuser -s "$p" 2>/dev/null; then
          rm -rf -- "$p"
        fi
      done < <(${pkgs.findutils}/bin/find /tmp -maxdepth 1 \( -name 'mongo-mem-*' -o -name 'mongodb-*.sock' \) -mmin +360 -print0)
    '';
  };
  systemd.timers.tmp-mongo-mem-cleanup = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnCalendar = "*-*-* 04:30:00 Asia/Hong_Kong"; Persistent = true; };
  };

  # ================= borg target: second copy of pi's vaultwarden ==============
  # Now that Vaultwarden lives on pi, warden stores pi's off-box Vaultwarden
  # snapshot over the tailnet (Tailscale SSH is disabled so sshd/forced-command
  # authorizedKeys work cleanly over 100.68.142.0).
  services.borgbackup.repos.vaultwarden = {
    path = "/var/lib/borgbackup/vaultwarden";
    authorizedKeys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEGCE/ZBhRcSE+HnDdd3GbfFNZtkS9kve8Czesf9ZssW pi-borg-warden"
    ];
    quota = "10G";
  };
}
