# Shared media/streaming apps for the devices that import this set. Apps
# with narrower device scope live in the device's own config.
_: {
  apps = {
    # Only wanted by mp4.
    "tv.arte.plus7" = {
      name = "ARTE";
      "if" = {
        "ro.product.device" = "clover";
      };
    };
    "dev.pschmitt.jollyfin" = {
      name = "JollyFin";
      store = "github";
      repo = "pschmitt/jollyfin";
      asset = "^jollyfin-.*-phone-arm64-v8a-release\\.apk$";
    };
    # Not wanted on px5 (redfin).
    "au.com.shiftyjelly.pocketcasts" = {
      name = "Pocket Casts";
      "if" = {
        not = {
          "ro.product.device" = "redfin";
        };
      };
    };
    "com.google.android.youtube" = {
      name = "YouTube";
    };
  };
}
