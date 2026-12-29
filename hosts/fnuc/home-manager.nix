{ config, pkgs, ... }:
{
  imports = [
    ../../profiles/specializations/server/interactive/browser.nix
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
    ];

    services = {
      # No graphical session here, which jcalapi waits for elsewhere
      jcalapi.wantedBy = [ "default.target" ];
      terminal-browser-headless.enable = true;
    };
  };
}
