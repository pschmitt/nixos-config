{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.system.autoUpgrade;
  upgrade = pkgs.writeShellApplication {
    name = "nixos-upgrade-with-unlock";
    runtimeInputs = [
      config.system.build.nixos-rebuild
      config.systemd.package
      config.nix.package
      inputs.nixos-needsreboot.packages.${pkgs.stdenv.hostPlatform.system}.default
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.jq
    ];
    text = builtins.readFile ./scripts/autoupgrade-reboot.sh;
  };
  # --fallback would compile locally what a cache fails to serve.
  flags = if cfg.offloadBuilds then lib.remove "--fallback" cfg.flags else cfg.flags;
in
{
  options.system.autoUpgrade.offloadBuilds = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = ''
      Build everything expensive on the remote builders (`nix.buildMachines`)
      before upgrading. The upgrade fails, and the current system stays, when
      no builder is available.
    '';
  };

  config = {
    # Let controllers pull and confirm the pending initrd before rebooting.
    system.autoUpgrade.allowReboot = lib.mkForce true;

    systemd.services.nixos-upgrade = {
      environment = {
        UPGRADE_FLAKE = lib.mkIf cfg.offloadBuilds cfg.flake;
        UPGRADE_HOST = lib.mkIf cfg.offloadBuilds config.networking.hostName;
        UPGRADE_OFFLOAD_BUILDS = lib.mkIf cfg.offloadBuilds "1";
        UPGRADE_OPERATION = cfg.operation;
        REBOOT_WINDOW_LOWER = if cfg.rebootWindow == null then "" else cfg.rebootWindow.lower;
        REBOOT_WINDOW_UPPER = if cfg.rebootWindow == null then "" else cfg.rebootWindow.upper;
      };
      script = lib.mkForce ''
        exec ${lib.getExe upgrade} ${
          toString (flags ++ lib.optional (cfg.channel == null && cfg.upgrade) "--upgrade")
        }
      '';
    };
  };
}
