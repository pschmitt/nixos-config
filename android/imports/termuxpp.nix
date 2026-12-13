# TermuxPP replaces Termux and its plugin apps (Termux:API, :Boot, :Tasker):
# the API and Tasker components are built into the one app. Only a "latest"
# pre-release is published, which the github store falls back to.
_: {
  apps = {
    "dev.pschmitt.termux" = {
      name = "TermuxPP";
      store = "github";
      repo = "pschmitt/termuxpp";
      asset = "^termux-app_apt-android-7-release_arm64-v8a\\.apk$";
    };
  };
}
