{
  imports = [
    ../../profiles/features/network/roflnet.nix
    ../../profiles/features/nix-build-limits.nix
    ../../profiles/specializations/openstack-vm
    ../../profiles/specializations/server

    ./hardware.nix
    ./host.nix
    ./nfs.nix
    ./packages.nix
    ./services.nix
  ];

  hardware.disko.openstack = {
    tfVarsFile = ./tf-vars.json;
    data = {
      enable = true;
      srvSymlink = true;
    };
  };

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "25.11";
}
