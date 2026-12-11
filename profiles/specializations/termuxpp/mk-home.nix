# Builds a TermuxPP host's guest Home Manager configuration, as mkHost does
# for NixOS hosts (`termuxppHostConfigs` in flake.nix).
{ inputs }:
let
  pkgs = import inputs.nixpkgs {
    system = "aarch64-linux";
    config.allowUnfree = true;
    overlays = builtins.attrValues (import ../../../overlays { inherit inputs; }) ++ [
      (import ../../../overlays/termuxpp)
    ];
  };
in
hostname:
{
  homeModule ? ../../../hosts/${hostname}/home.nix,
  extraModules ? [ ],
  ...
}:
inputs.home-manager.lib.homeManagerConfiguration {
  inherit pkgs;
  extraSpecialArgs = {
    inherit inputs hostname;
    guiEnable = false;
  };
  modules = [
    ./home.nix
    inputs.nixos-config-private.homeManagerModules.console
    (inputs.nixos-config-private.outPath + "/hm/termuxpp-builders.nix")
    (inputs.nixos-config-private.outPath + "/hm/termuxpp-cache.nix")
    (inputs.nixos-config-private.outPath + "/modules/main-user.nix")
    (../../../hosts + "/${hostname}/prompt.nix")
    homeModule
    ({ config, lib, ... }: {
      sops.defaultSopsFile = lib.mkDefault (
        inputs.nixos-config-private.outPath + "/hosts/${hostname}/secrets.sops.yaml"
      );
      sops.age.sshKeyPaths = lib.mkDefault [ "${config.home.homeDirectory}/.ssh/id_ed25519" ];
      host.sopsFile = inputs.nixos-config-private.outPath + "/hosts/${hostname}/secrets.sops.yaml";
    })
  ]
  ++ extraModules;
}
