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

    imports = map (name: "${imports}/${name}.yaml") [
      "adb"
      "apps"
      "payments"
      "base"
      "chat"
      "fitness"
      "lineageos"
      "obtainium"
      "shopping"
      "tasker"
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
        store = "url";
        # FIXME This isn't a valid URL. The APK is hosted on apkmirror.com
        url = "https://prjkt.io/dock";
      }
    ];
  };
}
