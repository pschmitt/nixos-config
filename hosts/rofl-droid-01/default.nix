{
  imports = [
    ../../modules/disko/openstack-luks-btrfs.nix
    ../../profiles/features/containers/docker.nix
    ../../profiles/specializations/server
    ../../services/autoupgrade-reboot.nix
    ../../services/luks-ssh-unlock/push-client.nix

    ./adb-tunnel.nix
    ./hardware.nix
    ./prompt.nix
    ./redroid.nix
  ];

  # The default push user (luks-ssh-unlock-push-<host>) is longer than the
  # 31 characters Linux allows; the controllers use the same name (fleet.nix).
  services.luks-ssh-unlock.activationScript.push.user = "luks-push-rofl-droid-01";

  hardware.disko.openstack.rootDiskId =
    (builtins.fromJSON (builtins.readFile ./tf-vars.json)).disks.root.id;

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "26.11";
}
