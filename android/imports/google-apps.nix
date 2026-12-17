# Google apps installed on the selected device configs. Keep these out of
# the shared Android baseline so devices can omit the bundle by not importing it.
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
    "com.google.android.deskclock" = {
      name = "Clock";
    };
    "com.google.android.contacts" = {
      name = "Contacts";
    };
    "com.google.android.apps.docs" = {
      name = "Drive";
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
    "com.google.android.dialer" = {
      name = "Phone";
    };
    "com.google.android.apps.photos" = {
      name = "Photos";
    };
  };
}
