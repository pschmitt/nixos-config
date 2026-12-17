{
  imports = [
    ../../modules/disko/openstack-luks-btrfs.nix
    ../../profiles/features/network/roflnet.nix
    ../../profiles/features/work/vpn/openvpn.nix
    ../../profiles/specializations/server
    ../../services/autoupgrade-reboot.nix
    ../../services/luks-ssh-unlock/push-client.nix

    ./hardware.nix
    ./luks-data.nix
    ./prompt.nix
    ./routing.nix
    ./vpn.nix
  ];

  hardware.disko.openstack.rootDiskId =
    (builtins.fromJSON (builtins.readFile ./tf-vars.json)).disks.root.id;

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "26.11";
}
