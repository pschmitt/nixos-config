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
  imports = [ ./native-files.nix ];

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
    nixpp.nativeFiles.".config/termuxpp/boot/adb-tcp-port.sh".source = bootScript;
  };
}
