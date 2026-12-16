{
  imports = [
    ../../modules/disko/openstack-luks-btrfs.nix
    ../../profiles/specializations/rofl-build-node
    ../../services/circus/agent.nix
    ../../services/autoupgrade-reboot.nix
    ../../services/luks-ssh-unlock/push-client.nix

    ./prompt.nix
    ./proprietary-sources.nix
  ];

  hardware.disko.openstack.rootDiskId =
    (builtins.fromJSON (builtins.readFile ./tf-vars.json)).disks.root.id;

  # Circus CI build agent (services/circus/README.md): reaches the
  # queue-runner on rofl-15.
  services.circus.agent.runnerHost = "rofl-15";

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "25.11";
}
