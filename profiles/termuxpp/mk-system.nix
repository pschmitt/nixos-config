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
  # termuxpp's `nixpp.setup`: setup.conf, lease and cache keys (private).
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
        # The bootstrap's `nixpp setup` defaults (etc/nixpp/setup.conf), the
        # upgrade lease and the cache keys.
        nixpp = {
          inherit setup;
          upgrade = {
            flake = "github:pschmitt/nixos-config/main";
            # `nixpp upgrade --rworker` leases a native ARM runner. Phones
            # reach no OpenStack worker, so no other profile is listed.
            lease.profiles = [ "gh-aarch64" ];
          };
        };
      }
    )
  ]
  ++ extraModules;
}
