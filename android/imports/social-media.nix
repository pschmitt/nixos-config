# Social media apps, shared across every device that imports this -- a
# device that doesn't want a specific entry excludes itself via if:,
# same pattern as imports/banking.nix.
_: {
  apps = {
    # Wanted by p11 (grizzly) only.
    "com.reddit.frontpage" = {
      name = "Reddit";
      "if" = {
        "ro.product.device" = "grizzly";
      };
    };
    # Wanted by px5 (redfin) and p11 (grizzly), not mp4 (clover).
    "org.joinmastodon.android" = {
      name = "Mastodon";
      "if" = {
        not = {
          "ro.product.device" = "clover";
        };
      };
    };
    # Only wanted by mp4.
    "com.twitter.android" = {
      name = "X";
      "if" = {
        "ro.product.device" = "clover";
      };
    };
    # Not currently wanted -- commented out on purpose.
    # "com.plebstr.client".name = "Openvibe";
  };
}
