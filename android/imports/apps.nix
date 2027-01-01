# Common apps shared across every device config via `imports`. Add or
# remove an entry here to change the shared baseline everywhere at once,
# instead of copy-pasting into each device's own apps list. Only apps
# identically configured across all current device configs (px5/mp4/zf10)
# live here -- anything device-specific stays in that device's own file.
_: {
  apps = {
    # Only has a rolling "latest" prerelease, which declaroid falls back to
    "dev.pschmitt.alles" = {
      name = "Alles";
      store = "github";
      repo = "pschmitt/alles";
      asset = "app-arm64-v8a-release\\.apk$";
    };
    "org.fdroid.fdroid" = {
      name = "F-Droid";
      store = "url";
      url = "https://f-droid.org/F-Droid.apk";
    };
    # Not on F-Droid proper: FUTO's own F-Droid repo; declaroid checks its
    # index against the repo's signing certificate fingerprint.
    "org.futo.inputmethod.latin" = {
      name = "FUTO Keyboard";
      store = "fdroid";
      fdroid_repo = {
        url = "https://app.futo.org/fdroid/repo";
        fingerprint = "39D47869D29CBFCE4691D9F7E6946A7B6D7E6FF4883497E6E675744ECDFA6D6D";
      };
    };
    "org.mozilla.firefox" = {
      name = "Firefox";
    };
    "io.homeassistant.companion.android" = {
      name = "Home Assistant";
    };
    "com.artemchep.keyguard" = {
      name = "Keyguard";
    };
    # p11 (grizzly) only.
    "com.duosecurity.duomobile" = {
      name = "Duo Mobile";
      "if" = {
        "ro.product.device" = "grizzly";
      };
    };
    "moe.shizuku.privileged.api" = {
      # Same package as Shizuku, but another signing key: switching from
      # another build needs an uninstall first.
      name = "Shizuku-Next";
      store = "github";
      repo = "rushiranpise/Shizuku-Next";
      asset = "^shizuku-v.*-next\\.apk$";
    };
    "pl.solidexplorer2" = {
      name = "Solid Explorer";
    };
  };
}
