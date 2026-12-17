# p11 (grizzly): its declaroid device config, `declaroidConfigurations.p11` in
# flake.nix (see declaroid's docs/nix-configurations.md). The shared
# app lists are the modules under ./imports.
_: {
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
