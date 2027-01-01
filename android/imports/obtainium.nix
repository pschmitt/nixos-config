# Obtainium itself, plus repo-tracking entries shared across devices via
# `imports`. The auto-tracking setting applies to every device importing
# this file; device-specific entries can still live in that device's own
# `obtainium:` list.
{ lib, ... }:
{
  obtainium_auto_track = lib.mkDefault true;
  apps = {
    "dev.imranr.obtainium.fdroid" = {
      name = "Obtainium";
      store = "fdroid";
      # state.installed = false;
    };
  };
  # obtainium = [
  #   {
  #     pkg = "org.breezyweather";
  #     url = "https://github.com/breezy-weather/breezy-weather";
  #   }
  #   {
  #     pkg = "dev.pschmitt.jollyfin";
  #     url = "https://github.com/pschmitt/jollyfin";
  #     settings.includePrereleases = true;
  #   }
  #   {
  #     pkg = "moe.shizuku.privileged.api";
  #     url = "https://github.com/rushiranpise/Shizuku-Next";
  #   }
  # ];
}
