# Builds a TermuxPP host's nixpp guest system with termuxpp's
# lib.nixppSystem, as mkHost builds a NixOS host with nixosSystem
# (`termuxppHostConfigs` in flake.nix). termuxpp brings the system modules,
# its Home Manager modules and the native files; this adds our user, our
# Home Manager configuration (home-manager.nix) and our settings.
{ inputs }:
let
  pkgs = import inputs.nixpkgs {
    system = "aarch64-linux";
    config.allowUnfree = true;
    overlays = builtins.attrValues (import ../../overlays { inherit inputs; }) ++ [
      inputs.termuxpp.overlays.default
      (import ../../overlays/termuxpp)
    ];
  };
  # The private lease settings, shared with the bootstrap's setup.conf.
  setup = import ./setup-values.nix {
    inherit (inputs.nixpkgs) lib;
    inherit inputs;
  };
in
hostname:
{
  systemModule ? ../../hosts/${hostname}/system.nix,
  homeModule ? ../../hosts/${hostname}/home.nix,
  extraModules ? [ ],
  ...
}:
inputs.termuxpp.lib.nixppSystem {
  inherit pkgs;
  specialArgs = { inherit inputs hostname; };
  modules = [
    ../../modules/main-user.nix
    (inputs.nixos-config-private.outPath + "/modules/main-user.nix")
    ./home-manager.nix
    ./ssh-client.nix
    inputs.termuxpp.nixppModules.adb-reverse-tunnel
    inputs.termuxpp.nixppModules.sshd
    systemModule
    (
      { config, ... }:
      {
        # The host's own Home Manager settings.
        home-manager.users.${config.mainUser.username}.imports = [ homeModule ];
      }
    )
    (
      { config, ... }:
      {
        networking.hostName = hostname;
        sops.defaultSopsFile = inputs.nixos-config-private.outPath + "/hosts/${hostname}/secrets.sops.yaml";
        user = {
          name = config.mainUser.username;
          home = toString config.mainUser.homeDirectory;
        };
        # The private `nixpp setup` config of the bootstrap.
        system.nativePrefix = [
          {
            path = "etc/nixpp/setup.conf";
            source = "${import ./setup-config.nix { inherit pkgs inputs; }}";
            mode = "0600";
          }
        ];
        nixpp.upgrade = {
          flake = "github:pschmitt/nixos-config/main";
          # `nixpp upgrade --rworker` leases a native ARM runner through the
          # rworker controller with the phone's own key (the cache
          # credentials are the cache's). Phones reach no OpenStack worker,
          # so no other profile is listed.
          lease = {
            inherit (setup.values) controller;
            controller_host_key = setup.controllerHostKey;
            owner = "${setup.values.user}@${hostname}";
            key = "${config.user.home}/.ssh/id_ed25519";
            profiles = [ "gh-aarch64" ];
            ssh_inputs = setup.values.sshInputs or [ ];
          };
        };
      }
    )
  ]
  ++ extraModules;
}
