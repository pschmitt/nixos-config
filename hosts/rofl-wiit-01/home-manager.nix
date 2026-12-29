{ config, ... }:
{
  # Keep the user timers running while nobody is logged in.
  users.users.${config.mainUser.username}.linger = true;

  home-manager.users.${config.mainUser.username} = {
    imports = [
      ../../services/claude-work-warmup.nix
      ../../services/terminal-browser-headless.nix
    ];

    services = {
      # No graphical session here, which jcalapi waits for elsewhere
      jcalapi.wantedBy = [ "default.target" ];
      terminal-browser-headless.enable = true;
    };
  };
}
