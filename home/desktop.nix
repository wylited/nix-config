# Desktop-only Home Manager configuration (scout-darwin, scout-asahi).
{ config, lib, pkgs, inputs, ... }:

{
  imports = [
    inputs.zen-browser.homeModules.twilight
  ];

  programs.zen-browser = {
    enable = true;
  };

  programs.vesktop = {
    enable = true;

    vencord.settings = {
      autoUpdate = true;
      autoUpdateNotification = true;
      notifyAboutUpdates = true;

      plugins = {
        ClearURLs.enabled = true;
        FixYoutubeEmbeds.enabled = true;
      };
    };
  };

  fonts.fontconfig.enable = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin true;

  xdg.configFile."fontconfig/fonts.conf" = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    text = ''
      <?xml version="1.0"?>
      <!DOCTYPE fontconfig SYSTEM "fonts.dtd">
      <fontconfig>
        <include ignore_missing="yes">conf.d</include>
        <dir>~/.nix-profile/share/fonts</dir>
        <dir>/Applications/Nix Apps</dir>
        <dir>/System/Library/Fonts</dir>
        <dir>/Library/Fonts</dir>
        <dir>~/Library/Fonts</dir>
      </fontconfig>
    '';
  };

  home.sessionVariables = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    FONTCONFIG_FILE = "${config.xdg.configHome}/fontconfig/fonts.conf";
  };

  # Symlink ~/.config/doom directly to the checked-out literate Doom tree so
  # Doom can tangle *.el and write custom.el while git tracks the .org sources.
  xdg.configFile."doom".source =
    config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/research/homelab/config/home/doom";
}
