# zf10 (Asus Zenfone 10), declared in Nix (programs.declaroid.devices).
# The shared app lists stay YAML under ./imports (mp4 and px5 import them
# too), read live from the checkout like the YAML device configs.
{ config, ... }:
let
  imports = "${config.home.homeDirectory}/devel/private/pschmitt/nixos-config.git/android/imports";
in
{
  programs.declaroid.devices.zf10 = {
    device = "EU_AI2302";
    store = "gplay";
    # CPU ABI of the phone: picks the build of per-ABI F-Droid apps when locking on a host
    abi = "arm64-v8a";

    imports = map (name: "${imports}/${name}.yaml") [
      "apps"
      "payments"
      "base"
      "chat"
      "fitness"
      "lineageos"
      "obtainium"
      "shopping"
      "termuxpp"
      "vpn"
    ];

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

    root.enabled = false;

    settings = [
      {
        namespace = "system";
        key = "time_12_24";
        value = "24";
      }
      {
        namespace = "global";
        key = "adb_allowed_connection_time";
        value = "0";
      }
    ];

    # `declaroid lock -c ~/.config/declaroid/devices/zf10.yaml -o android/zf10.lock.json`
    lockFile = ./zf10.lock.json;

    apps = [
      # Insurance & Health
      {
        name = "TK-App";
        pkg = "de.tk.tkapp";
      }
      {
        name = "TK-Ident";
        pkg = "de.tk.apps.android.tkident";
      }
      # Security
      {
        name = "Authy";
        pkg = "com.authy.authy";
      }
      {
        name = "LuxTrust Mobile";
        pkg = "com.LuxTrustMobile";
      }
      # System
      {
        name = "Hyperion Launcher";
        pkg = "projekt.launcher";
      }
      {
        name = "hyperion dock";
        pkg = "projekt.hyperion.dock";
        # Only distributed via APKMirror: keep the APK here, `declaroid lock`
        # pins it and `declaroid fetch --push` puts it into the binary cache.
        store = "local";
        path = "~/.local/share/declaroid/apks/hyperion-dock.apk";
      }
    ];
  };
}
