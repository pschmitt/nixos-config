{ config, ... }:
{
  imports = [
    ../../profiles/specializations/workstation
    ../../services/nixos-installer-boot-entry.nix

    ./fprintd.nix
    ./hardware-configuration.nix
    ./networking.nix
    ./prompt.nix
    ./zsh.nix
  ];

  dotfiles.desktop.browser.node.enable = true;

  home-manager.users.${config.mainUser.username} = {
    imports = [ ../../modules/home-manager/orbiscreen.nix ];
    programs.orbiscreen.enable = true;
    services.gnome-keyring.autoUnlockSops = true;
  };

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "25.11";
}
