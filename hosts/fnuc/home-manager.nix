{ config, pkgs, ... }:
{
  imports = [
    ../../profiles/specializations/server/interactive/browser.nix
    ../../services/moshi-hook.nix
  ];

  home-manager.users.${config.mainUser.username} = _: {
    imports = [
      ../../modules/home-manager/claude-remote-control.nix

      ../../services/agy-warmup.nix
      ../../services/terminal-browser-headless.nix
      ./immich-mcp.nix
    ];

    home.packages = [
      pkgs.desktui
      # kitten icat for fzf-preview images (the outer terminal is a remote kitty)
      pkgs.kitty
    ];

    services = {
      terminal-browser-headless.enable = true;
    };
    programs.kubeconfigSnapshot.automatic.enable = true;
  };
}
