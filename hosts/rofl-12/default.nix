{
  imports = [
    ../../profiles/base/users/home-assistant.nix
    ../../profiles/features/network/roflnet.nix
    ../../profiles/features/nix-build-limits.nix
    ../../profiles/specializations/openstack-vm
    ../../profiles/specializations/server

    ./hardware.nix
    ./host.nix
    ./nfs-client.nix
    ./services.nix
  ];

  hardware.disko.openstack = {
    tfVarsFile = ./tf-vars.json;
    extraSubvolumes."@monero-wallet-rpc" = "/var/lib/monero-wallet-rpc";
  };

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "25.11";
}
