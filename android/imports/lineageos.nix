# Google's own bundled/first-party apps, for LineageOS devices running
# GApps over AOSP (px5/mp4/zf10 -- unlike p11, a regular stock Pixel; see
# imports/google-pixel.nix for that). Shared via `imports` -- consolidates
# what used to be split between imports/apps.nix (Gmail/Gboard/Maps,
# already identically present on every device) and each device's own
# scattered per-app entries (Contacts/Phone/Calendar/Clock/Photos/Drive/
# YouTube/Messages/Camera/Files by Google). A device that wants a
# different convergence state for one of these (e.g. px5's Camera,
# installed but disabled) sets it in its own apps.<pkg> (the module system
# merges both entries; lib.mkForce replaces a value).
_: {
  apps = {
    "com.google.android.GoogleCamera" = {
      name = "Camera";
      state = {
        installed = false;
      };
    };
    "com.google.android.calendar" = {
      name = "Calendar";
    };
    # A pre-existing org.lineageos.* app on LineageOS devices (not something
    # declaroid ever installed) -- Etar is LineageOS's own calendar app (fork
    # of AOSP Calendar, same com.android.calendar.AllInOneActivity but its own
    # pkg id), kept installed but disabled in favor of Google's Calendar
    # above since it can't be uninstalled.
    # Gated on ro.lineage.build.version rather than a device list (unlike the
    # AOSP-named Contacts/Phone/Clock entries below, which key off "not
    # zf10" since com.android.* pkgs can show up on any AOSP-derived ROM) --
    # org.lineageos.* pkgs are LineageOS-specific, so any current or future
    # LineageOS device in the fleet should match, not just today's px5/mp4.
    # The "*" glob sentinel matches any non-empty value (px5/mp4 are both on
    # "23.2" today, but a plain version match would silently stop working the
    # next time LineageOS is upgraded); ro.lineage.version itself isn't
    # usable here since it embeds the build date and is unique per device.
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
    "com.google.android.deskclock" = {
      name = "Clock";
    };
    # A pre-existing AOSP system app on some devices (not something declaroid
    # ever installed) -- kept installed but disabled in favor of Google's
    # Clock above, since it's a different pkg and can't be uninstalled.
    # zf10 (ASUS_AI2302) never had it preinstalled, so it's excluded via if:
    # rather than attempting a doomed gplay install of a pkg with no real
    # Play Store listing.
    "com.android.deskclock" = {
      name = "Clock (AOSP)";
      state = {
        installed = true;
        disabled = true;
      };
      "if" = {
        not = {
          "ro.product.device" = "ASUS_AI2302";
        };
      };
    };
    "com.google.android.contacts" = {
      name = "Contacts";
    };
    # A pre-existing AOSP system app on some devices (not something declaroid
    # ever installed) -- kept installed but disabled in favor of Google's
    # Contacts above, since it's a different pkg and can't be uninstalled.
    # zf10 (ASUS_AI2302) never had it preinstalled, so it's excluded via if:
    # rather than attempting a doomed gplay install of a pkg with no real
    # Play Store listing.
    "com.android.contacts" = {
      name = "Contacts (AOSP)";
      state = {
        installed = true;
        disabled = true;
      };
      "if" = {
        not = {
          "ro.product.device" = "ASUS_AI2302";
        };
      };
    };
    # Not wanted on px5 (redfin).
    "com.google.android.apps.docs" = {
      name = "Drive";
      "if" = {
        not = {
          "ro.product.device" = "redfin";
        };
      };
    };
    "com.google.android.apps.nbu.files" = {
      name = "Files by Google";
      state = {
        installed = false;
      };
    };
    "com.google.android.inputmethod.latin" = {
      name = "Gboard";
    };
    "com.google.android.gm" = {
      name = "Gmail";
    };
    "com.google.android.apps.maps" = {
      name = "Maps";
    };
    "com.google.android.apps.messaging" = {
      name = "Messages";
    };
    # A pre-existing AOSP system app on some devices (not something declaroid
    # ever installed) -- kept installed but disabled in favor of Google's
    # Messages above, since it's a different pkg and can't be uninstalled.
    # zf10 (ASUS_AI2302) never had it preinstalled, so it's excluded via if:
    # rather than attempting a doomed gplay install of a pkg with no real
    # Play Store listing.
    "com.android.messaging" = {
      name = "Messages (AOSP)";
      state = {
        installed = true;
        disabled = true;
      };
      "if" = {
        not = {
          "ro.product.device" = "ASUS_AI2302";
        };
      };
    };
    "com.google.android.dialer" = {
      name = "Phone";
    };
    # A pre-existing AOSP system app on some devices (not something declaroid
    # ever installed) -- kept installed but disabled in favor of Google's
    # Phone above, since it's a different pkg and can't be uninstalled.
    # zf10 (ASUS_AI2302) never had it preinstalled, so it's excluded via if:
    # rather than attempting a doomed gplay install of a pkg with no real
    # Play Store listing.
    "com.android.dialer" = {
      name = "Phone (AOSP)";
      state = {
        installed = true;
        disabled = true;
      };
      "if" = {
        not = {
          "ro.product.device" = "ASUS_AI2302";
        };
      };
    };
    # Not wanted on px5 (redfin): it keeps LineageOS's Glimpse instead.
    "com.google.android.apps.photos" = {
      name = "Photos";
      "if" = {
        not = {
          "ro.product.device" = "redfin";
        };
      };
    };
    # A pre-existing org.lineageos.* app on LineageOS devices (not something
    # declaroid ever installed) -- Glimpse is LineageOS's own gallery app,
    # kept installed but disabled in favor of Google's Photos above since it
    # can't be uninstalled. (com.android.gallery3d, the actual legacy AOSP
    # gallery pkg, is also present but has no launcher activity and is
    # already disabled out of the box on both px5 and mp4 -- dead weight, not
    # a real competing app, so it's not declared here.)
    # Gated on ro.lineage.build.version, same reasoning/caveat as the
    # Etar entry above. Not on px5 (redfin), which has no Google Photos and
    # keeps Glimpse as its gallery.
    "org.lineageos.glimpse" = {
      name = "Photos (Glimpse/LineageOS)";
      state = {
        installed = true;
        disabled = true;
      };
      "if" = {
        "ro.lineage.build.version" = "*";
        not = {
          "ro.product.device" = "redfin";
        };
      };
    };
  };
}
