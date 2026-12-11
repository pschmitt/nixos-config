# Home Manager inside the guest system, the nixpp counterpart of Home
# Manager's NixOS module: `home-manager.users.<name>` holds the user's Home
# Manager modules and the system evaluates them with its own pkgs (as
# `useGlobalPkgs` does), so the HM generation belongs to this system
# generation. A guest has a single user, `user.name`.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.home-manager;
in
{
  options.home-manager = {
    users = lib.mkOption {
      type = lib.types.attrsOf lib.types.deferredModule;
      default = { };
      description = "Home Manager configuration of the guest user, keyed by `user.name`.";
    };
    extraSpecialArgs = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      description = "Extra `specialArgs` passed to Home Manager.";
    };
  };

  config = lib.mkIf (cfg.users != { }) {
    assertions = [
      {
        assertion = builtins.attrNames cfg.users == [ config.user.name ];
        message = "home-manager.users can only configure the guest user ${config.user.name}.";
      }
    ];
    home-manager.configuration = inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      inherit (cfg) extraSpecialArgs;
      modules = [ cfg.users.${config.user.name} ];
    };
  };
}
