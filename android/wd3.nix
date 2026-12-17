# Google TV Streamer 4K (kirkwood): its declaroid device config,
# `declaroidConfigurations.wd3` in flake.nix. It does not import the shared
# ./imports modules, which are meant for phones and tablets.
_: {
  device = "kirkwood";
  # Keep the apps the TV has that are not listed here.
  enforce = false;
  adb = {
    start_cmd = "zhj adb::connect wolfgang-der-iii.lan";
  };
  profiles = [
    {
      name = "main";
      id = 0;
    }
  ];
  apps = {
    "com.pschmitt.keywatch" = {
      name = "KeyWatch";
      store = "github";
      repo = "pschmitt/keywatch";
      asset = "^keywatch-.*\\.apk$";
    };
  };
}
