# p11 (grizzly): its declaroid device config, `declaroidConfigurations.p11` in
# flake.nix (see declaroid's docs/nix-configurations.md). The shared
# app lists are the modules under ./imports.
{ lib, ... }:
{
  device = "grizzly";
  # CPU ABI of the phone: picks the build of per-ABI F-Droid apps when locking on a host
  abi = "arm64-v8a";
  imports = [
    ./imports/ai.nix
    ./imports/apps.nix
    ./imports/banking.nix
    ./imports/payments.nix
    ./imports/base.nix
    ./imports/chat.nix
    ./imports/devel.nix
    ./imports/fitness.nix
    ./imports/google-apps.nix
    # ./imports/lineageos.nix
    ./imports/google-pixel.nix
    ./imports/hack.nix
    ./imports/homelab.nix
    ./imports/iot.nix
    ./imports/lulz.nix
    ./imports/media.nix
    ./imports/navigation.nix
    ./imports/obtainium.nix
    ./imports/productivity.nix
    ./imports/productivity-personal.nix
    ./imports/shopping.nix
    ./imports/social-media.nix
    ./imports/termuxpp.nix
    ./imports/vpn.nix
  ];
  adb = {
    start_cmd = "zhj adb::connect p11.lan";
  };
  profiles = [
    {
      name = "main";
      id = 0;
    }
  ];
  root = {
    enabled = false;
  };
  # Charging optimization "Limit to 80 %" (the only limit a Pixel offers);
  # merges with the settings of imports/base.nix.
  settings = {
    charging_limit = 80;
  };
  apps = {
    "app.opentodo".name = "OpenTodo";
    "com.ebay.kleinanzeigen".name = "Kleinanzeigen";
    "blue.anika.wolle" = {
      name = "Stricknani";
      store = "github";
      repo = "pschmitt/stricknani";
      asset = "^stricknani-.*-app-arm64-v8a-release\\.apk$";
    };
    "com.brother.ptouch.iprintandlabel".name = "iPrint&Label";
    "com.topdon.topInfrared".name = "TopInfrared";
    "com.tibber.android".name = "Tibber";
    "com.zdf.android.mediathek".name = "ZDF";
    "de.avm.android.myfritz2".name = "MyFRITZ!App";
    "com.governikus.ausweisapp2".name = "AusweisApp";
    # Immich in the system photo picker. The allowlist entry it needs is a
    # DeviceConfig flag, set over adb (declaroid only does SettingsProvider):
    #   device_config override mediaprovider allowed_cloud_providers \
    #     com.google.android.apps.photos.cloudpicker,com.immichpicker.app
    "com.immichpicker.app" = {
      name = "Immich Picker";
      store = "github";
      repo = "9dc/immich-media-picker";
      asset = "^immich-media-picker-v.*\\.apk$";
    };
    "com.lidl.eci.lidlplus".name = "Lidl Plus";
    "com.lumiunited.aqarahome.play".name = "Aqara Home";
    "com.meross.meross".name = "Meross";
    "com.orbiscreen.android" = {
      name = "OrbiScreen";
      store = "github";
      repo = "shadow-x78/orbiscreen";
      asset = "^orbiscreen-android-release\\.apk$";
    };
    "de.idealo.android".name = "idealo";
    "de.tk.apps.android.tkident".name = "TK-Ident";
    "de.tk.tkapp".name = "TK";
    "dev.pschmitt.tagesschau" = {
      name = "tagesschau";
      store = "github";
      repo = "pschmitt/tagesschau";
      asset = "^tagesschau-android-.*-app-release\\.apk$";
    };
    "fr.doctolib.www".name = "Doctolib";
    "io.netbird.client".name = "NetBird";
    # Removed by imports/google-apps.nix, but wanted here
    "com.google.android.GoogleCamera".state.installed = lib.mkForce true;
    "app.alextran.immich".name = "Immich";
    "org.breezyweather" = {
      name = "Breezy Weather";
      store = "github";
      repo = "breezy-weather/breezy-weather";
      asset = "^breezy-weather-arm64-v8a-.*_standard\\.apk$";
    };
    "com.todoist".name = "Todoist";
    "org.joinmastodon.android" = {
      name = "Mastodon";
    };
    "com.google.android.apps.walletnfcrel".name = "Google Wallet";
    "com.netflix.mediaclient".name = "Netflix";
    # Navigation & Travel
    "de.hafas.android.db" = {
      name = "DB Navigator";
    };
    # Misc
    "de.ka.kamedi.heat_it" = {
      name = "heat it";
    };
  };
}
