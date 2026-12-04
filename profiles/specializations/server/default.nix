# See also: https://github.com/nix-community/srvos
{
  lib,
  pkgs,
  inputs,
  ...
}:
{
  imports = [
    ../../base
    ../../features/network
    ../../../services/mail

    ../../base/users/nix-remote-builder.nix
    ../../../services/autoupgrade.nix
    ../../../services/initrd-luks-ssh-unlock.nix

    ../../hardware/openstack-wiit.nix
    ../../hardware/oci.nix

    ./ansible.nix
    ./audit.nix
    ./btrfs-balance.nix
    ./boot.nix
    ./firewall.nix
    ./interactive/dotfiles.nix
    ./monit.nix
    ./monit-clock-watch.nix
    ./networking.nix
    ./restic.nix
    ./snapper.nix
  ];

  hardware.type = lib.mkDefault "server";
  hardware.biosBoot = lib.mkDefault true;

  services.syncthing.managed.server = true;

  services.dbus.implementation = "broker";

  programs.nix-index-database.comma.enable = true;

  # curl comes with every system, git with profiles/base.
  environment.systemPackages = with pkgs; [
    dnsutils
    htop
    jq
    tmux
    util-linux
    inputs.tmux-slay.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];
}
