# Google TV Streamer 4K (kirkwood): its declaroid device config,
# `declaroidConfigurations.wd3` in flake.nix. It does not import the shared
# ./imports modules, which are meant for phones and tablets.
# Cast Fix and the screensaver are our own builds, kept in ~/Backups; how each was built
# is in the Obsidian note "Wolfgang der III (Google TV Streamer) setup".
# dev.pschmitt.adbhub.helper is not listed: adbhub installs it itself.
let
  builds = "/home/pschmitt/Backups/wolfgang-der-iii/cleanyourtv";
  build = name: file: {
    inherit name;
    store = "local";
    path = "${builds}/${file}";
  };
in
_: {
  device = "kirkwood";
  # CPU ABI of the TV, for picking the Play builds when locking on a host
  abi = "armeabi-v7a";
  store = "gplay";
  # Keep the apps the TV has that are not listed here.
  enforce = false;
  adb = {
    start_cmd = "zhj adb::connect wolfgang-der-iii.lan";
  };
  # The launcher follows the system setting
  settings.clock = "24h";
  profiles = [
    {
      name = "main";
      id = 0;
    }
  ];
  apps = {
    # Streaming
    "com.amazon.amazonvideo.livingroom".name = "Prime Video";
    "com.github.damontecres.wholphin".name = "Wholphin";
    "com.google.android.youtube.tv".name = "YouTube";
    "com.google.android.youtube.tvmusic".name = "YouTube Music";
    "com.netflix.ninja".name = "Netflix";
    "com.zdf.android.mediathek".name = "ZDF";
    "de.swr.avp.ard.tv".name = "ARD Mediathek";
    "org.jellyfin.androidtv".name = "Jellyfin";
    "org.moonfin.androidtv".name = "Moonfin";
    "tv.arte.plus7".name = "ARTE";
    # VPN
    "com.tailscale.ipn".name = "Tailscale";
    "io.netbird.client".name = "NetBird";
    # Launcher and Remote Access: releases of pschmitt/cleanyourtv, its
    # wolfgang branch (weather line, no greeting, short date)
    "com.gathin.tvhome" = {
      name = "Home";
      store = "github";
      repo = "pschmitt/cleanyourtv";
      asset = "^cleanyourtv-launcher\\.apk$";
    };
    "io.github.maxhayim.remoteaccess" = {
      name = "Remote Access";
      store = "github";
      repo = "pschmitt/cleanyourtv";
      asset = "^cleanyourtv-remote-access\\.apk$";
    };
    # pschmitt/castfix, a fork of thayford/castfix with a watchdog
    "com.thayford.castfix" = build "Cast Fix" "addons/castfix-1.3.1.2.apk";
    "io.github.thewombraider.dvdtv" = build "DVD screensaver" "addons/dvd-tv.apk";
    "com.pschmitt.keywatch" = {
      name = "KeyWatch";
      store = "github";
      repo = "pschmitt/keywatch";
      asset = "^keywatch-.*\\.apk$";
    };
    # Pinned: it keeps network ADB up, and 0.4 puts its web API behind an
    # access code. Upgrade only next to the TV and check port 5555 after a reboot.
    "com.tpn.adbautoenable" = {
      name = "ADB Auto Enable";
      store = "url";
      url = "https://github.com/mouldybread/adb-auto-enable/releases/download/v0.3.5/ADB-auto-enable-0.3.5.apk";
    };
  };
}
