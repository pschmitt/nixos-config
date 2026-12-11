# Phones and tablets plugged into fnuc, reachable from elsewhere with
# `adb connect fnuc:<port>` (direct mode: no adb-over-TCP needed on the
# device). Only trusted (mesh) interfaces pass the firewall.
{
  services.adb-proxy = {
    enable = true;
    # Wi-Fi ADB connections die whenever a device dozes or leaves the Wi-Fi;
    # look for lost ones often (a client that finds none reconnects at once).
    connectInterval = 30;
    devices = {
      # Zenfone 10
      zf10 = {
        match = "ASUS_AI2302";
        port = 15555;
      };
      # Mi Pad 4 (Wi-Fi ADB from fnuc while USB is down; USB wins otherwise)
      mp4 = {
        match = "clover";
        port = 15556;
        # Wi-Fi ADB first, then the tablet's reverse SSH tunnel (it keeps
        # one open to fnuc's loopback).
        connect = [
          "mi-pad-4.lan:5555"
          "127.0.0.1:15566"
        ];
        reverseTunnel.port = 15566;
      };
      # Pixel 11 Pro: no automatic Wi-Fi ADB connection (the user's own
      # phone); proxied while on USB or after a manual `adb connect`.
      p11 = {
        match = "grizzly";
        port = 15557;
      };
      # Pixel 5: proxied while on USB or after a manual `adb connect`.
      px5 = {
        match = "redfin";
        port = 15558;
      };
    };
  };
}
