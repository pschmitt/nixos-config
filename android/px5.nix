# Pixel 5 (redfin): its declaroid device config, `declaroidConfigurations.px5` in
# flake.nix (see declaroid's docs/nix-configurations.md). The shared
# app lists are the modules under ./imports.
_: {
  device = "redfin";
  # CPU ABI of the phone: picks the build of per-ABI F-Droid apps when locking on a host
  abi = "arm64-v8a";
  imports = [
    ./imports/apps.nix
    ./imports/payments.nix
    ./imports/base.nix
    ./imports/fitness.nix
    ./imports/lineageos.nix
    ./imports/homelab.nix
    ./imports/iot.nix
    ./imports/lulz.nix
    ./imports/media.nix
    ./imports/modules.nix
    ./imports/obtainium.nix
    ./imports/productivity.nix
    ./imports/productivity-personal.nix
    ./imports/root.nix
    ./imports/shopping.nix
    ./imports/social-media.nix
    ./imports/termuxpp.nix
  ];
  adb = {
    start_cmd = "zhj adb::connect px5.lan";
  };
  profiles = [
    {
      name = "main";
      id = 0;
    }
  ];
  root = {
    enabled = true;
    framework = "apatch";
    # Written by Home Manager from SOPS (home-manager/devel/android.nix), so
    # grants apply without a reboot. A string, not a Nix path: a path would
    # copy the key into the store.
    superkey_file = "~/.config/declaroid/px5-apatch.key";
  };
  # APatch 11 only mounts a module's system/ files through a metamodule. This
  # one mounts like Magisk does on mp4 (magic mount: bind mounts, no overlayfs),
  # so modules such as declaroid's privileged F-Droid take effect after a reboot.
  modules = {
    magic_mount_rs = {
      name = "Magic Mount-rs";
      source = "github";
      repo = "Tools-cx-app/meta-magic_mount-rs";
      asset = "arm64\\.zip$";
    };
  };
  # Stop charging at 70 % (LineageOS charging control); merges with the
  # settings of imports/base.nix.
  settings = {
    charging_limit = 70;
  };
  apps = {
    # Finance: no banking apps on px5 (no imports/banking.nix), only Trade
    # Republic, like mp4.
    "de.traderepublic.app" = {
      name = "Trade Republic";
    };
    # Development
    "com.github.android" = {
      name = "GitHub";
    };
    # Launcher
    "com.kieronquinn.app.smartspacer" = {
      name = "Smartspacer";
      store = "github";
      repo = "KieronQuinn/Smartspacer";
    };
    # Lets screenshots and screen recordings capture FLAG_SECURE windows in
    # every app. An LSPosed module: needs Vector (imports/modules.nix), which
    # declaroid enables with the System Framework and System UI scopes.
    "io.github.lsposed.disableflagsecure" = {
      name = "Enable Screenshot";
      store = "github";
      repo = "LSPosed/DisableFlagSecure";
      xposed = {
        scope = [
          "system"
          "com.android.systemui"
        ];
      };
    };
  };
}
