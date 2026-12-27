{ config, ... }:
{
  # Keep the user timers running while nobody is logged in.
  users.users.${config.mainUser.username}.linger = true;

  home-manager.users.${config.mainUser.username} = {
    imports = [
      ../../services/claude-work-warmup.nix
      ../../services/terminal-browser-headless.nix
    ];

    services.terminal-browser-headless.enable = true;
  };
}
