# Productivity apps, shared across every device that imports this -- a
# device that doesn't want a specific entry excludes itself via if:,
# same pattern as imports/banking.nix.
_: {
  apps = {
    # Not wanted on px5 (redfin).
    "com.nextcloud.client" = {
      name = "Nextcloud";
      "if" = {
        not = {
          "ro.product.device" = "redfin";
        };
      };
    };
    # Retired from the Play Store; archived APK pulled from px5.
    # Not wanted on px5 (redfin) anymore.
    "com.fujitsu.pfu.scansnapcloudeu" = {
      name = "ScanSnap Cloud";
      store = "url";
      url = "https://blobs.brkn.lol/android/apps/ScanSnapCloud-1.8.2-55.apk";
      "if" = {
        not = {
          "ro.product.device" = "redfin";
        };
      };
    };
    # Wanted by px5 (redfin) and zf10 (ASUS_AI2302), not mp4 (clover).
    "com.github.catfriend1.syncthingfork" = {
      name = "Syncthing-Fork";
      store = "fdroid";
      "if" = {
        not = {
          "ro.product.device" = "clover";
        };
      };
    };
    # Wanted by mp4 (and p11), not zf10 (ASUS_AI2302) or px5 (redfin).
    "com.fibelatti.pinboard" = {
      name = "Pinkt";
      store = "izzyondroid";
      "if" = {
        not = {
          "or" = [
            {
              "ro.product.device" = "ASUS_AI2302";
            }
            {
              "ro.product.device" = "redfin";
            }
          ];
        };
      };
    };
  };
}
