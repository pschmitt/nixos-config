{ config, ... }:
{
  home-manager.users.${config.mainUser.username} = {
    imports = [ ../../services/terminal-browser-headless.nix ];

    services.terminal-browser-headless.enable = true;
  };
}
