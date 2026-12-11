{ pkgs, ... }:
{
  # Auto Tab Discard keeps its prefs flat in storage.local.
  programs.firefox.profiles.default.extensions.settings.${pkgs.firefox-addons.auto-tab-discard.addonId} =
    {
      force = true;
      settings = {
        # Never discard pinned tabs
        pinned = true;
      };
    };
}
