{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.nixpp.adbTcpPort;
  # A native boot script: TermuxPP's Boot component only reads the native
  # home and runs scripts with Android's shell, so no guest paths here.
  bootScript = pkgs.writeText "adb-tcp-port.sh" ''
    #!/system/bin/sh
    # Android forgets the adbd TCP port on reboot; reopen it (needs root).
    su -c 'setprop service.adb.tcp.port ${toString cfg}; stop adbd; start adbd'
  '';
in
{
  options.nixpp.adbTcpPort = lib.mkOption {
    type = lib.types.nullOr lib.types.port;
    default = null;
    example = 5555;
    description = ''
      TCP port for adbd (ADB over the network) that a TermuxPP boot script
      opens at every boot through root. Null leaves ADB over the network alone.
    '';
  };

  config = lib.mkIf (cfg != null) {
    home.activation.installAdbTcpBootScript = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      case "''${NIXPP_RUNTIME:-}" in
        /android/*/.local/share/termuxpp-nix)
          adbBoot="''${NIXPP_RUNTIME%/.local/share/termuxpp-nix}/.config/termuxpp/boot/adb-tcp-port.sh"
          run ${pkgs.coreutils}/bin/install -Dm700 ${bootScript} "$adbBoot.new"
          run ${pkgs.coreutils}/bin/mv -fT -- "$adbBoot.new" "$adbBoot"
          unset adbBoot
          ;;
      esac
    '';
  };
}
