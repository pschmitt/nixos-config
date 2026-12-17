# Mi Pad 4 (clover): its declaroid device config, `declaroidConfigurations.mp4` in
# flake.nix (see declaroid's docs/nix-configurations.md). The shared
# app lists are the modules under ./imports.
_: {
  device = "clover";
  # CPU ABI of the phone: picks the build of per-ABI F-Droid apps when locking on a host
  abi = "arm64-v8a";
  # On the tablet on purpose, not managed (needed for a login approval flow):
  # never removed by `apply --enforce` (declaroid docs/config.md, `keep:`).
  keep = [ "de.traderepublic.app" ];
  imports = [
    ./imports/apps.nix
    ./imports/base.nix
    ./imports/chat.nix
    ./imports/lineageos.nix
    ./imports/google-apps.nix
    ./imports/homelab.nix
    ./imports/lulz.nix
    ./imports/media.nix
    ./imports/modules.nix
    ./imports/obtainium.nix
    ./imports/productivity.nix
    ./imports/root.nix
    ./imports/shopping.nix
    ./imports/social-media.nix
    ./imports/termuxpp.nix
  ];
  adb = {
    start_cmd = "zhj adb::connect mi-pad-4.lan";
  };
  profiles = [
    {
      name = "main";
      id = 0;
    }
  ];
  root = {
    enabled = true;
    framework = "magisk";
  };
  # Stop charging at 70 % (LineageOS charging control); merges with the
  # settings of imports/base.nix.
  settings = {
    charging_limit = 70;
  };
  apps = {
    "app.alextran.immich".name = "Immich";
    "de.swr.avp.ard".name = "ARD Mediathek";
    "com.zdf.android.mediathek".name = "ZDF";
    "org.lineageos.glimpse" = {
      name = "Photos (Glimpse/LineageOS)";
      state = {
        installed = true;
        disabled = true;
      };
    };
    # Banking & Finance
    "com.kaching.merchant" = {
      name = "SumUp Business";
    };
    # Chat
    # Own apps
    "dev.pschmitt.syncwich" = {
      name = "Syncwich";
      store = "github";
      repo = "pschmitt/syncwich";
      asset = "^syncwich-.*-app-arm64-v8a-release\\.apk$";
    };
    "blue.anika.wolle" = {
      name = "Stricknani";
      store = "github";
      repo = "pschmitt/stricknani";
      asset = "^stricknani-.*-app-arm64-v8a-release\\.apk$";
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
