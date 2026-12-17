# Apps that only make sense on a device rooted with Magisk or APatch, imported
# by px5/mp4. zf10 (KernelSU) sets its own grants in zf10.nix.
_: {
  # Apps that get su (declaroid's root.grants): Magisk grants it at once,
  # APatch after the next reboot. Other grants are left alone.
  root.grants = [
    # adb shell
    "com.android.shell"
    # TermuxPP (imports/termuxpp.nix) runs su for the nixpp guest system.
    "dev.pschmitt.termux"
  ];

  apps = {
    # Installs whichever root framework this device itself is configured
    # for (mp4: magisk -- fails to patch its boot.img at all, kernel
    # probably compiled without KALLSYMS; px5: apatch), via root.framework:
    # type: config -- reads it from this same resolved config, not a
    # getprop, so this stays correct for any future device regardless of
    # its actual codename, unlike matching on ro.product.device the way
    # this used to. Both mp4.nix/px5.nix pin root.framework explicitly.
    "me.bmax.apatch" = {
      name = "APatch";
      # Not on F-Droid: GitHub releases only.
      store = "github";
      repo = "bmax121/APatch";
      asset = "^APatch_.*-release-signed\\.apk$";
      "if" = {
        "root.framework" = {
          type = "config";
          value = "apatch";
        };
      };
    };
    "com.topjohnwu.magisk" = {
      name = "Magisk";
      store = "github";
      repo = "topjohnwu/Magisk";
      # The release also carries a stub app-debug.apk.
      asset = "^Magisk-v.*\\.apk$";
      "if" = {
        "root.framework" = {
          type = "config";
          value = "magisk";
        };
      };
    };
    # Replaces WebUI X + MMRL -- a standalone KernelSU WebUI implementation,
    # same "module WebUI viewer" role, one app instead of two. Only makes
    # sense alongside Magisk itself, not APatch, same as what it replaced.
    # Three release assets (debug/release/release-mappings.zip, the last
    # not even an APK); asset: picks the plain release build.
    "io.github.a13e300.ksuwebui" = {
      name = "KsuWebUI";
      store = "github";
      repo = "adivenxnataly/KsuWebUI";
      asset = "release\\.apk$";
      "if" = {
        "root.framework" = {
          type = "config";
          value = "magisk";
        };
      };
    };
    "com.valhalla.thor" = {
      name = "Thor App Manager";
      store = "gplay";
    };
    "io.github.hddq.restoid" = {
      name = "Restoid";
      store = "fdroid";
    };
    "gr.nikolasspyr.integritycheck" = {
      name = "Play Integrity API Checker";
    };
  };
}
