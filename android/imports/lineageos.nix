# LineageOS preinstalled apps that are kept disabled when another app is
# preferred. Google apps live in google-apps.nix and are imported per-device.
_: {
  apps = {
    "org.lineageos.etar" = {
      name = "Calendar (Etar/LineageOS)";
      state = {
        installed = true;
        disabled = true;
      };
      "if" = {
        "ro.lineage.build.version" = "*";
      };
    };
    "com.android.deskclock" = {
      name = "Clock (AOSP)";
      state = {
        installed = true;
        disabled = true;
      };
    };
    "com.android.contacts" = {
      name = "Contacts (AOSP)";
      state = {
        installed = true;
        disabled = true;
      };
    };
    "com.android.messaging" = {
      name = "Messages (AOSP)";
      state = {
        installed = true;
        disabled = true;
      };
    };
    "com.android.dialer" = {
      name = "Phone (AOSP)";
      state = {
        installed = true;
        disabled = true;
      };
    };
  };
}
