# Google's Android emulator, headless and rendered in software
# (services.android-emulator). Its adbd listens on 127.0.0.1:5555;
# adbTunnel brings it to an adbhub.
#
# - playStore: the image with the Play Store. It is a release build without
#   `adb root` and only talks to authorised adb keys: adbPublicKeyFile is
#   handed over at boot, so nobody has to confirm it on the screen. Android
#   stores the key on its first boot only.
# - Without it: the userdebug image, with `adb root` and open adb.
# - root: KernelSU, for apps and modules; independent of playStore.
#
# The images cannot share user data: to switch playStore (or to start over),
# stop the service and delete /var/lib/android-emulator.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkEnableOption
    mkIf
    mkOption
    types
    ;

  cfg = config.services.android-emulator;

  # 37.0 is Android 17.
  platformVersion = "37.0";
  imageType = if cfg.playStore then "google_apis_playstore" else "google_apis";
  abi = "x86_64";
  imageDir = "system-images/android-${platformVersion}/${imageType}/${abi}";

  sdk =
    (pkgs.androidenv.composeAndroidPackages {
      includeEmulator = true;
      includeSystemImages = true;
      platformVersions = [ platformVersion ];
      systemImageTypes = [ imageType ];
      abiVersions = [ abi ];
    }).androidsdk;

  kernelsuRamdisk = pkgs.callPackage ./kernelsu-ramdisk.nix {
    ramdisk = "${sdk}/libexec/android-sdk/${imageDir}/ramdisk.img";
  };

  avdConfig = (pkgs.formats.keyValue { }).generate "avd-config.ini" {
    "AvdId" = "droid";
    "PlayStore.enabled" = if cfg.playStore then "yes" else "no";
    "abi.type" = abi;
    "avd.ini.encoding" = "UTF-8";
    "disk.dataPartition.size" = cfg.dataSize;
    "fastboot.forceColdBoot" = "yes";
    "hw.accelerometer" = "yes";
    "hw.audioInput" = "no";
    "hw.battery" = "yes";
    "hw.cpu.arch" = abi;
    "hw.cpu.ncore" = cfg.cores;
    "hw.gpu.enabled" = "yes";
    "hw.gpu.mode" = "swiftshader";
    "hw.keyboard" = "yes";
    "hw.lcd.density" = 320;
    "hw.lcd.height" = 1600;
    "hw.lcd.width" = 720;
    "hw.mainKeys" = "no";
    "hw.ramSize" = cfg.memory;
    "hw.sdCard" = "no";
    "image.sysdir.1" = "${imageDir}/";
    "tag.display" = if cfg.playStore then "Google Play" else "Google APIs";
    "tag.id" = imageType;
    "vm.heapSize" = 512;
  };

  emulator = pkgs.writeShellApplication {
    name = "android-emulator";
    runtimeInputs = [ pkgs.coreutils ];
    runtimeEnv = {
      ADB_PUBLIC_KEY_FILE = cfg.adbPublicKeyFile;
      ANDROID_HOME = "${sdk}/libexec/android-sdk";
      AVD_CONFIG = avdConfig;
      TRUE_BIN = lib.getExe' pkgs.coreutils "true";
    }
    // lib.optionalAttrs cfg.root.enable {
      RAMDISK = "${kernelsuRamdisk}/ramdisk.img";
    };
    text = builtins.readFile ./scripts/android-emulator.sh;
  };
in
{
  imports = [ ./adb-tunnel.nix ];

  options.services.android-emulator = {
    enable = mkEnableOption "a headless Android emulator";
    playStore = mkOption {
      type = types.bool;
      default = true;
      description = "Use the image with the Play Store instead of the one with `adb root`.";
    };
    root.enable = mkEnableOption "root with KernelSU, granted to the adb shell from the start";
    adbPublicKeyFile = mkOption {
      type = types.str;
      default = inputs.nixos-config-private.outPath + "/data/adbhub.pub";
      defaultText = lib.literalMD "the adbhub's public key";
      description = "Public adb key that Android authorises on its first boot.";
    };
    cores = mkOption {
      type = types.ints.positive;
      default = 6;
      description = "CPU cores of the device.";
    };
    memory = mkOption {
      type = types.ints.positive;
      default = 8192;
      description = "Memory of the device in MiB.";
    };
    dataSize = mkOption {
      type = types.str;
      default = "64G";
      description = "Size of the data partition, set when it is created.";
    };
  };

  config = mkIf cfg.enable {
    nixpkgs.config.android_sdk.accept_license = true;

    users.users.android-emulator = {
      isSystemUser = true;
      group = "android-emulator";
      extraGroups = [ "kvm" ];
      home = "/var/lib/android-emulator";
    };
    users.groups.android-emulator = { };

    systemd.services.android-emulator = {
      description = "Android emulator (headless)";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      environment.HOME = config.users.users.android-emulator.home;
      serviceConfig = {
        ExecStart = lib.getExe emulator;
        User = "android-emulator";
        Group = "android-emulator";
        StateDirectory = "android-emulator";
        StateDirectoryMode = "0700";
        Restart = "always";
        RestartSec = 10;
        # The guest shuts down cleanly on SIGTERM.
        TimeoutStopSec = 90;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
      };
    };

    services.monit.checks.android-emulator = {
      type = "host";
      address = "127.0.0.1";
      group = "android";
      restartUnit = "android-emulator.service";
      conditions = ''
        if failed port 5555 type tcp for 5 cycles then restart
        if 3 restarts within 30 cycles then alert
      '';
    };
  };
}
