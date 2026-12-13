# Apps used across the homelab's rooted Android devices. Keep this separate from
# the general baseline so a device-specific config can opt into the homelab set
# without installing it on the Zenfone. Both current targets use arm64-v8a.
_: {
  apps = {
    "dev.pschmitt.nyetbox" = {
      name = "Nyetbox";
      store = "github";
      repo = "pschmitt/nyetbox";
      asset = "^nyetbox-.*-app-arm64-v8a-release\\.apk$";
    };
  };
}
