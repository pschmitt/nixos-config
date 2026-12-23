# rofl-droid-02 (the rooted emulator, modules/android-emulator): its declaroid
# device config, `declaroidConfigurations.rofl-droid-02` in flake.nix. It does
# not import the shared ./imports modules, which are meant for phones and
# tablets.
_: {
  device = "emu64xa";
  abi = "x86_64";
  store = "fdroid";
  # Keep what gets installed by hand.
  enforce = false;
  adb = {
    # Loopback proxy of adbhub on fnuc (hosts/fnuc/adbhub.nix)
    start_cmd = "adb connect 127.0.0.1:15561";
  };

  profiles = [
    {
      name = "main";
      id = 0;
    }
  ];

  # KernelSU is part of the emulator's ramdisk and always lets the adb shell
  # have root. No `grants`: declaroid can only set KernelSU's on arm64.
  root = {
    enabled = true;
    framework = "kernelsu";
  };

  modules = {
    zygisksu = {
      name = "Zygisk Next";
      source = "github";
      repo = "Dr-TSNG/ZygiskNext";
    };
    zygisk_vector = {
      name = "Vector";
      source = "github";
      repo = "JingMatrix/Vector";
      asset = "Release\\.zip$";
    };
  };

  apps = {
    # Lets screenshots and streams show protected (FLAG_SECURE) windows.
    "io.github.lsposed.disableflagsecure" = {
      name = "Enable Screenshot";
      store = "github";
      repo = "LSPosed/DisableFlagSecure";
      xposed.scope = [
        "system"
        "com.android.systemui"
      ];
    };
    # Same version as the module in modules/android-emulator/kernelsu-ramdisk.nix
    "me.weishu.kernelsu" = {
      name = "KernelSU";
      store = "github";
      repo = "tiann/KernelSU";
      asset = "^KernelSU_.*-release\\.apk$";
    };
  };
}
