# IoT/smart-home apps -- split into its own category file rather than
# assuming every device does, same pattern as imports/social-media.nix.
_: {
  apps = {
    # Not wanted on px5 (redfin).
    "cloud.shelly.smartcontrol" = {
      name = "Shelly Smart Control";
      "if" = {
        not = {
          "ro.product.device" = "redfin";
        };
      };
    };
    "io.nuki" = {
      name = "Nuki Smart Lock";
    };
    # Not wanted on px5 (redfin).
    "com.mcu.reolink" = {
      name = "Reolink";
      "if" = {
        not = {
          "ro.product.device" = "redfin";
        };
      };
    };
    # Not wanted on px5 (redfin).
    "com.lgeha.nuts" = {
      name = "LG ThinQ";
      "if" = {
        not = {
          "ro.product.device" = "redfin";
        };
      };
    };
  };
}
