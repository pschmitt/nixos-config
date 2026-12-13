# First-party Google/Pixel apps that ship preinstalled on stock Pixel
# firmware (unlike imports/lineageos.nix, which is the GApps
# package overlay + AOSP/Google convergence state for px5/mp4/zf10's
# custom ROMs) -- exists so a stock Pixel device doesn't show its
# out-of-the-box app set as "unconfigured" on every diff.
_: {
  apps = {
    "com.google.android.apps.docs.editors.docs" = {
      name = "Google Docs";
    };
    "com.google.android.apps.magazines" = {
      name = "Google News";
    };
    "com.google.android.apps.translate" = {
      name = "Google Translate";
    };
    "com.google.android.apps.chromecast.app" = {
      name = "Google Home";
    };
    "com.google.android.apps.wear.companion" = {
      name = "Wear OS";
    };
    "com.google.android.apps.subscriptions.red" = {
      name = "Google One";
    };
    "com.google.android.apps.wearables.maestro.companion" = {
      name = "Pixel Buds";
    };
    "com.google.android.apps.pixel.aurelius" = {
      name = "Journal";
    };
    "com.google.android.apps.labs.language.tailwind" = {
      name = "Tailwind";
    };
  };
}
