# zf10 (Asus Zenfone 10): its declaroid device config,
# `declaroidConfigurations.zf10` in flake.nix (see declaroid's
# docs/nix-configurations.md). The shared app lists are the modules under
# ./imports.
_: {
  imports = [
    ./imports/apps.nix
    ./imports/payments.nix
    ./imports/base.nix
    ./imports/chat.nix
    ./imports/fitness.nix
    ./imports/lineageos.nix
    ./imports/obtainium.nix
    ./imports/shopping.nix
    ./imports/termuxpp.nix
    ./imports/vpn.nix
  ];

  device = "EU_AI2302";
  store = "gplay";
  # CPU ABI of the phone: picks the build of per-ABI F-Droid apps when locking on a host
  abi = "arm64-v8a";

  profiles = [
    {
      name = "main";
      id = 0;
    }
    {
      name = "island";
      id = 10;
    }
  ];

  root = {
    enabled = true;
    framework = "kernelsu";
    grants = [ "com.android.shell" ];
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

  # Asus Battery care: its lowest charging limit (80, 90 or 100) and
  # "Steady charging"; merges with the settings of imports/base.nix.
  settings = {
    charging_limit = 80;
    slow_charging = true;
  };

  apps = {
    "dev.pschmitt.termux".rootGrant = true;
    "io.github.lsposed.disableflagsecure" = {
      name = "Enable Screenshot";
      store = "github";
      repo = "LSPosed/DisableFlagSecure";
      xposed.scope = [
        "system"
        "com.android.systemui"
      ];
    };
    "me.weishu.kernelsu" = {
      name = "KernelSU";
      store = "github";
      repo = "tiann/KernelSU";
      asset = "^KernelSU_.*-release\\.apk$";
    };
    "org.lsposed.lsprivilege" = {
      name = "LSPrivilege";
      store = "github";
      repo = "LSPosed/LSPrivilege";
      asset = "^LSPrivilege-release\\.apk$";
    };
    # Insurance & Health
    "de.tk.tkapp".name = "TK-App";
    "de.tk.apps.android.tkident".name = "TK-Ident";
    # Security
    "com.authy.authy".name = "Authy";
    "com.LuxTrustMobile".name = "LuxTrust Mobile";
    # System
    "projekt.launcher".name = "Hyperion Launcher";
    "projekt.hyperion.dock" = {
      name = "hyperion dock";
      # Only distributed via APKMirror: keep the APK here, `declaroid lock`
      # pins it and `declaroid fetch --push` puts it into the binary cache.
      store = "local";
      path = "~/.local/share/declaroid/apks/hyperion-dock.apk";
    };
  };
}
