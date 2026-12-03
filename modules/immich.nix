# modules/immich.nix — plan 12 §2: native services.immich + VAAPI + native ML.
{ config, lib, pkgs, ... }:
{
  # Expose Mesa VAAPI drivers at /run/opengl-driver/lib/dri (radeonsi_drv_video.so
  # for the Cezanne iGPU). Without this, ffmpeg fails libva init and falls back
  # to software transcoding.
  hardware.graphics.enable = true;

  services.immich = {
    enable = true;
    host = "0.0.0.0";    # reachable on tailnet and LAN (port 2283 opened below)
    port = 2283;
    mediaLocation = "/srv/immich";
    accelerationDevices = [ "/dev/dri" ];  # iGPU VAAPI for video transcode
    machine-learning = {
      enable = true;
      environment.MACHINE_LEARNING_WORKER_TIMEOUT = lib.mkForce "900";
    };
  };

  # VAAPI access: /dev/dri/renderD128 is root:render 0660.
  users.users.immich.extraGroups = [ "render" ];

  systemd.services.immich-machine-learning.serviceConfig = {
    MemoryHigh = "1536M";
    MemoryMax = "2G";
  };

  systemd.tmpfiles.rules = [
    "d /srv/immich 0750 immich immich -"
  ];

  # Nightly DB dump (PLAN §0 backups).
  services.postgresqlBackup = {
    enable = true;
    startAt = lib.mkDefault "*-*-* 03:15:00";
    databases = [ "immich" ];
    compression = "zstd";
  };

  # :2283 is reachable on the tailnet and on the LAN (fast same-network uploads).
  networking.firewall.allowedTCPPorts = [ 2283 ];
}
