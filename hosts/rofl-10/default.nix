{
  imports = [
    ../../profiles/base/users/github-actions.nix
    ../../profiles/base/users/k8s-backdoor.nix
    ../../profiles/features/network/ha-sshfs.nix
    ../../profiles/features/network/roflnet.nix
    ../../profiles/features/nix-build-limits.nix
    ../../profiles/specializations/openstack-vm
    ../../profiles/specializations/server

    ./browserless-public.nix
    ./hardware.nix
    ./host.nix
    ./nfs.nix
    ./nginx-checks.nix
    ./nix-cache.nix
    ./rworker.nix
    ./service-identities.nix
    ./services.nix
    ./storage.nix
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
