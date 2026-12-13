# Fitness/health-tracker apps, shared across every device that imports
# this -- a device that doesn't want a specific entry excludes itself
# via if:, same pattern as imports/banking.nix.
_: {
  apps = {
    # Gadgetbridge and its helper: not wanted on zf10 (ASUS_AI2302) or px5
    # (redfin).
    "nodomain.freeyourgadget.gadgetbridge.nightly" = {
      name = "Gadgetbridge (Nightly)";
      store = "github";
      repo = "pschmitt/Gadgetbridge";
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
    "nodomain.freeyourgadget.internethelper" = {
      name = "Internet Helper for Gadgetbridge";
      store = "fdroid";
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
    "org.breezyweather" = {
      name = "Breezy Weather";
      store = "github";
      repo = "breezy-weather/breezy-weather";
      asset = "^breezy-weather-arm64-v8a-.*_standard\\.apk$";
    };
  };
}
