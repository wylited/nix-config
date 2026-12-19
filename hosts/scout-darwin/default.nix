{ pkgs, self, inputs, ... }:

let
  androidPkgs = pkgs.androidenv.composeAndroidPackages;
  androidSdk = (androidPkgs {
    platformVersions = [ "36" ];
    buildToolsVersions = [ "35.0.0" "36.0.0" ];
  }).androidsdk;
in
{
  nixpkgs.hostPlatform = "aarch64-darwin";
  nixpkgs.config.allowUnfree = true;
  nixpkgs.config.android_sdk.accept_license = true;

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.gc = {
    automatic = true;
    interval = { Weekday = 0; Hour = 3; Minute = 0; };
    options = "--delete-older-than 30d";
  };

  # Agent CLIs are npm/bun globals (pi self-updates; nix can't own the prefix),
  # but a plain login shell must find them. nix-darwin's /etc/zshenv resets
  # PATH from set-environment, then sources this file — so prepending here is
  # the one seam that survives reboots. Without it `pi`/`omp` only resolve in
  # harness-injected shells (observed 2026-11-18: clean `zsh -lc` had neither).
  environment.etc."zshenv.local".text = ''
    export PATH="$HOME/.npm-global/bin:$HOME/.bun/bin:$PATH"
  '';

  environment.systemPackages = with pkgs; [
    inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex  # CLI; GUI app installed manually
    android-tools
    jdk21
    openvpn
    curl-impersonate
    cloudflared
    gost
    syncthing
    androidSdk
    bat
    catt
    bun
    clang
    tree
    google-cloud-sdk
    cocoapods
    watchman
    fastfetch
    glow
    coreutils-prefixed
    delta
    fd
    fish
    anki
    gh
    git
    go
    graphviz
    helix
    just
    nixfmt
    nodejs_24
    pandoc
    pnpm
    python3
    ripgrep
    rustup
    shellcheck
    uv
    vim
    wget
    yarn
    zig
    firefox
    google-chrome
    openscad
    raycast
    zoxide
    fzy
    fzf
    tmux
    direnv
    wireshark
    tshark
    ghidra
    bottom
    docker-client
    sshpass
    ffmpeg_7
    tinymist
    kitty
    postgresql
    jadx
    yaak
    dust
    tenv
    # Emacs binaries only — suppress the GUI app symlink so Spotlight resolves
    # "Emacs" to the ~/Applications client wrapper (attaches to the daemon).
    (pkgs.runCommand "emacs-bin" { } ''
      mkdir -p $out/bin
      ln -s ${pkgs.emacs}/bin/* $out/bin
    '')
    qbittorrent
    libtinfo
    esptool
    skimpdf
  ];

  fonts.packages = with pkgs; [
    symbola
    lexend
    iosevka
    nerd-fonts.fira-code
    nerd-fonts.iosevka
    nerd-fonts.symbols-only
    atkinson-hyperlegible
    raleway
    libertinus
  ];

  environment.variables = {
    ANDROID_HOME = "${androidSdk}/libexec/android-sdk";
    JAVA_HOME = "${pkgs.jdk21.home}";
  };

  programs.fish.enable = true;
  services.emacs.enable = true;

  # Tailscale runs from the standalone macOS GUI app (Tailscale.app), installed
  # by hand, not from this flake. Two tailscaled daemons cannot coexist: each is
  # a separate node with its own utun route and MagicDNS resolver. The app's
  # daemon owns launchd/state, and its CLI is
  # /Applications/Tailscale.app/Contents/MacOS/Tailscale -- so drop the nix
  # service (and the pkgs.tailscale CLI it puts in PATH, which targets the
  # wrong socket).
  services.tailscale.enable = false;

  # The (GUI app's) tailscaled owns /etc/resolver/ts.net: it rewrites the file
  # whenever DNS
  # config changes (now the 3-line "# Added by tailscaled" form with the IPv6
  # nameserver). nix-darwin's version is a read-only store symlink, which makes
  # tailscaled fail with "openat ts.net: path escapes from parent", and its
  # knownSha256Hashes whitelist only lists the old 1-line body -- so activation
  # aborts with "Unexpected files in /etc" after any tailscale update. Stop
  # managing the path and let the daemon write a real file; MagicDNS keeps
  # working because that file is exactly what tailscaled produces.
  environment.etc."resolver/ts.net".enable = false;

  users.knownUsers = [ "wyli" ];
  users.users.wyli = {
    uid = 501;
    home = "/Users/wyli";
    shell = pkgs.fish;
  };

  system.primaryUser = "wyli";

  system.defaults = {
    NSGlobalDomain = {
      KeyRepeat = 1;
      InitialKeyRepeat = 9;
      ApplePressAndHoldEnabled = false;
    };

    dock.autohide = true;

    LaunchServices.LSQuarantine = false;

    CustomUserPreferences."com.apple.dock" = {
      autohide-time-modifier = 0.5;
    };

    # Stop App Nap from throttling Emacs between keystrokes (input lag on macOS)
    CustomUserPreferences."org.gnu.Emacs" = {
      NSAppSleepDisabled = true;
      # macOS 26 event-loop fixes: trackpad scroll lag / delayed frames
      # (Emacs bug#80268)
      NSApplicationUpdateCycleEnabled = false;
      NSEventConcurrentProcessingEnabled = false;
    };
  };

  system.configurationRevision = self.rev or self.dirtyRev or null;
  system.stateVersion = 6;
}
