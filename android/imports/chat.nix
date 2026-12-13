# Chat/messaging apps, shared across every device that imports this -- the
# union of what px5/mp4/zf10 each had device-locally before. A device
# that doesn't want a specific entry excludes itself via if:, same
# pattern as imports/banking.nix.
_: {
  apps = {
    # Replaced by FluffyChat below -- commented out on purpose.
    # "io.element.android.x" = {
    #   name = "Element X";
    #   "if".not."ro.product.device" = "ASUS_AI2302";
    # };

    # Wanted by mp4 (clover), not zf10 (ASUS_AI2302); px5 has no chat apps.
    "chat.fluffy.fluffychat" = {
      name = "FluffyChat";
      "if" = {
        not = {
          "ro.product.device" = "ASUS_AI2302";
        };
      };
    };
    # Not wanted on mp4 (clover) or zf10 (ASUS_AI2302) -- same as WhatsApp.
    "org.thoughtcrime.securesms" = {
      name = "Signal";
      "if" = {
        not = {
          "or" = [
            {
              "ro.product.device" = "clover";
            }
            {
              "ro.product.device" = "ASUS_AI2302";
            }
          ];
        };
      };
    };
    # Not wanted on mp4 (clover) or zf10 (ASUS_AI2302).
    "com.whatsapp" = {
      name = "WhatsApp Messenger";
      "if" = {
        not = {
          "or" = [
            {
              "ro.product.device" = "clover";
            }
            {
              "ro.product.device" = "ASUS_AI2302";
            }
          ];
        };
      };
    };
  };
}
