{ config, ... }:
{
  imports = [
    ../../profiles/features/secure-boot.nix
    ../../profiles/features/work/elgato-stream-deck.nix
    ../../profiles/specializations/workstation
    ../../services/adbhub-node.nix
    ../../services/luks-ssh-unlock/push-client.nix
    ../../services/tmux-harness-web-client.nix
    ../../services/yow-bridge.nix

    ./audio.nix
    ./boot.nix
    ./crash-diagnostics.nix
    ./falcon-sensor-vm.nix
    ./gdm.nix
    ./hardware-configuration.nix
    ./initrd-wifi.nix
    ./kmscon.nix
    ./lumine-capture.nix
    ./mickey.nix
    ./noctalia-obs.nix
    ./power.nix
    ./prompt.nix
    ./user-services.nix
    ./wacom.nix
    ./zsh.nix
  ];

  dotfiles.desktop.browser.node.enable = true;

  # The work VPN is always on at rofl-wiit-01: not needed here.
  services.wiit-vpn.enable = false;

  home-manager.users.${config.mainUser.username} = {
    imports = [ ../../modules/home-manager/orbiscreen.nix ];

    programs.orbiscreen = {
      enable = true;
      settings.encode.preferred_encoder = "x264";
    };

    services.gnome-keyring.autoUnlockSops = true;

  };

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "25.11";
}
