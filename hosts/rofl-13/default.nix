{
  imports = [
    ../../profiles/specializations/rofl-build-node

    ./prompt.nix
  ];

  hardware.disko.openstack.tfVarsFile = ./tf-vars.json;

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "25.11";
}
