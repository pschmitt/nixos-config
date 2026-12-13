# Personal productivity apps -- wanted on px5 and p11 only, so this is
# selected by those two device configs directly instead of gating entries
# inside imports/productivity.nix with if: (that file stays the shared
# baseline, ungated).
_: {
  apps = {
    # Not wanted on px5 (redfin).
    "md.obsidian" = {
      name = "Obsidian";
      "if" = {
        not = {
          "ro.product.device" = "redfin";
        };
      };
    };
    "com.todoist" = {
      name = "Todoist";
    };
    # Not wanted on px5 (redfin).
    "de.dhl.paket" = {
      name = "DHL Paket";
      "if" = {
        not = {
          "ro.product.device" = "redfin";
        };
      };
    };
  };
}
