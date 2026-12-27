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
      inputs.nixos-needsreboot.packages.${pkgs.stdenv.hostPlatform.system}.default
      pkgs.coreutils
    ];
    text = builtins.readFile ./scripts/autoupgrade-reboot.sh;
  };
in
{
  # Let controllers pull and confirm the pending initrd before rebooting.
  system.autoUpgrade.allowReboot = lib.mkForce true;

  systemd.services.nixos-upgrade = {
    environment = {
      UPGRADE_OPERATION = cfg.operation;
      REBOOT_WINDOW_LOWER = if cfg.rebootWindow == null then "" else cfg.rebootWindow.lower;
      REBOOT_WINDOW_UPPER = if cfg.rebootWindow == null then "" else cfg.rebootWindow.upper;
    };
    script = lib.mkForce ''
      exec ${lib.getExe upgrade} ${
        toString (cfg.flags ++ lib.optional (cfg.channel == null && cfg.upgrade) "--upgrade")
      }
    '';
  };
}
