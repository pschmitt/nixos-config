{ inputs }:
let
  pkgs = import inputs.nixpkgs {
    system = "aarch64-linux";
    config.allowUnfree = true;
    overlays = builtins.attrValues (import ../../../overlays { inherit inputs; }) ++ [
      (import ../../../overlays/termuxpp)
    ];
  };
  mkHome =
    hostname:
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
        # Host-local guest Home Manager settings, when present.
        (
          let
            home = ../../../hosts + "/${hostname}/home.nix";
          in
          if builtins.pathExists home then home else { }
        )
        ({ config, lib, ... }: {
          sops.defaultSopsFile = lib.mkDefault (
            inputs.nixos-config-private.outPath + "/hosts/${hostname}/secrets.sops.yaml"
          );
          sops.age.sshKeyPaths = lib.mkDefault [ "${config.home.homeDirectory}/.ssh/id_ed25519" ];
          host.sopsFile = inputs.nixos-config-private.outPath + "/hosts/${hostname}/secrets.sops.yaml";
        })
      ];
    };
in
{
  zf10 = mkHome "zf10";
  p11 = mkHome "p11";
  mp4 = mkHome "mp4";
  px5 = mkHome "px5";
}
