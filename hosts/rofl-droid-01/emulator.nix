# Google's Android emulator with the Play Store, headless and rendered in
# software. adb-tunnel.nix brings its adbd (127.0.0.1:5555) to adbhub.
#
# The Play Store images have no adb root and only talk to authorised adb keys:
# the hub's public key is handed over at boot, so nobody has to confirm it on
# the screen. Android stores it on its first boot only; to change it (or to
# start over), stop the service and delete /var/lib/android-emulator.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # 37.0 is Android 17.
  platformVersion = "37.0";
  imageType = "google_apis_playstore";
  abi = "x86_64";

  sdk =
    (pkgs.androidenv.composeAndroidPackages {
      includeEmulator = true;
      includeSystemImages = true;
      platformVersions = [ platformVersion ];
      systemImageTypes = [ imageType ];
      abiVersions = [ abi ];
    }).androidsdk;

  avdConfig = (pkgs.formats.keyValue { }).generate "avd-config.ini" {
    "AvdId" = "droid";
    "PlayStore.enabled" = "yes";
    "abi.type" = abi;
    "avd.ini.encoding" = "UTF-8";
    "disk.dataPartition.size" = "64G";
    "fastboot.forceColdBoot" = "yes";
    "hw.accelerometer" = "yes";
    "hw.audioInput" = "no";
    "hw.battery" = "yes";
    "hw.cpu.arch" = abi;
    "hw.cpu.ncore" = 6;
    "hw.gpu.enabled" = "yes";
    "hw.gpu.mode" = "swiftshader";
    "hw.keyboard" = "yes";
    "hw.lcd.density" = 320;
    "hw.lcd.height" = 1600;
    "hw.lcd.width" = 720;
    "hw.mainKeys" = "no";
    "hw.ramSize" = 8192;
    "hw.sdCard" = "no";
    "image.sysdir.1" = "system-images/android-${platformVersion}/${imageType}/${abi}/";
    "tag.display" = "Google Play";
    "tag.id" = imageType;
    "vm.heapSize" = 512;
  };

  emulator = pkgs.writeShellApplication {
    name = "android-emulator";
    runtimeInputs = [ pkgs.coreutils ];
    runtimeEnv = {
      ADB_PUBLIC_KEY_FILE = inputs.nixos-config-private.outPath + "/data/adbhub.pub";
      ANDROID_HOME = "${sdk}/libexec/android-sdk";
      AVD_CONFIG = avdConfig;
      TRUE_BIN = lib.getExe' pkgs.coreutils "true";
    };
    text = builtins.readFile ./scripts/android-emulator.sh;
  };
in
{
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
}
