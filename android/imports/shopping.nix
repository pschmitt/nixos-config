# Shopping apps, shared across every device that imports this -- the
# union of what px5/mp4 each had device-locally before. A device that
# doesn't want a specific entry excludes itself via if:, same pattern as
# imports/banking.nix.
_: {
  apps = {
    # Wanted by mp4 (clover) and p11, not zf10 (ASUS_AI2302) or px5 (redfin).
    "com.amazon.mShop.android.shopping" = {
      name = "Amazon Shopping";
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
    # Wanted by p11 (grizzly).
    "de.edeka.genuss" = {
      name = "Edeka";
      "if" = {
        "ro.product.device" = "grizzly";
      };
    };
    # Wanted by p11 (grizzly).
    "com.wolt.android" = {
      name = "Wolt";
      "if" = {
        "ro.product.device" = "grizzly";
      };
    };
    # Not currently wanted -- commented out on purpose.
    # "com.pickery.app".name = "Flink";
  };
}
