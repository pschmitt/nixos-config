# Shared defaults imported by every device config. Its values are
# lib.mkDefault, so a device's own value wins; settings merge key by key.
{ lib, ... }:
{
  store = lib.mkDefault "gplay";
  enforce = lib.mkDefault true;
  grant_permissions = lib.mkDefault true;
  # Repos the F-Droid client gets, so it updates the apps from them too
  # (declaroid docs/fdroid.md). Those of izzyondroid/fdroid_repo apps, such
  # as FUTO's, are added anyway.
  fdroid = {
    repos = [
      {
        url = "https://fdroid.brkn.lol/repo";
        fingerprint = "579730edc1eb7054f3c522eef5c712492829c63157c3c881002d1f62a4db4e8b";
      }
    ];
  };
  settings = {
    clock = lib.mkDefault "24h";
    battery_percentage = lib.mkDefault true;
    raw = [
      {
        namespace = "global";
        key = "adb_allowed_connection_time";
        value = "0";
      }
    ];
  };
}
