# Media/streaming apps, imported by mp4 and px5 -- not zf10, no request
# to give it this set yet, rather than assuming every device wants the
# same media apps.
_: {
  apps = {
    "de.swr.avp.ard" = {
      name = "ARD Mediathek";
    };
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
    "com.netflix.mediaclient" = {
      name = "Netflix";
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
    "com.zdf.android.mediathek" = {
      name = "ZDF";
    };
    "com.google.android.youtube" = {
      name = "YouTube";
    };
  };
}
