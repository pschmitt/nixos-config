{ lib, ... }:
{
  imports = [
    # system
    ./audio.nix
    ./bluetooth.nix
    ./gpu.nix
    ./linger.nix

    # misc
    ./apps.nix
    ./browser.nix
    ./fonts.nix
    ./theme.nix

    # services
    ./gnome-keyring.nix
    ./libvirt.nix
    ./portal.nix
    ./services.nix
    ./snapper.nix
    ./v4l2loopback.nix

    # io
    ./keyboard.nix
    ./logitech-mouse.nix
    ./printers.nix
    ./touchpad.nix
  ];

  # Signal to Home Manager (guiEnable) that this host runs a desktop GUI.
  dotfiles.desktop.enable = lib.mkDefault true;

  # Display managers and desktop environments are opt-in roles — see
  # gdm.nix, gnome.nix and hyprland.nix in this directory. Hosts compose the
  # ones they actually run (e.g. the workstation profile picks hyprland + gnome
  # + gdm).
}

# vim: set ft=nix et ts=2 sw=2 :
