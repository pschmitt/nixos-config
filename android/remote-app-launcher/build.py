"""Build one launcher APK: an app icon on the home screen that starts
another app's activity with fixed extras (e.g. a scrcpy saved device).

Only resources and the manifest differ per app; the code is the prebuilt
classes.dex of remote.launcher.Launch. Needs aapt2, zipalign and apksigner
(build-tools) and the platform android.jar; the flake's app wraps this with
them (ANDROID_JAR, LAUNCHER_DEX, PATH).

Secrets such as tokens go in --config (a JSON file), never on the command
line:
  {
    "package": "dev.pschmitt.remote.tr",
    "label": "Trade Republic",
    "target": {"package": "com.scrcpy.remote",
               "activity": "com.scrcpy.remote.ui.MainActivity"},
    "extras": {"shortcutHost": "...", ...},
    "int_extras": {"shortcutPort": 15556}
  }
"""

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile
from xml.sax.saxutils import quoteattr

ANDROID_NS = "http://schemas.android.com/apk/res/android"


def manifest(cfg, version_code):
    target = cfg["target"]
    meta = [("target.package", target["package"]),
            ("target.activity", target["activity"])]
    if target.get("action"):
        meta.append(("target.action", target["action"]))
    # A string meta-data value that looks like a number would be stored as
    # one; Launch.java reads every value with String.valueOf, so that is fine.
    meta += [(f"extra.{k}", str(v)) for k, v in cfg.get("extras", {}).items()]
    meta += [(f"extra.int.{k}", str(int(v)))
             for k, v in cfg.get("int_extras", {}).items()]
    meta_xml = "\n".join(
        f"      <meta-data android:name={quoteattr(k)} android:value={quoteattr(v)} />"
        for k, v in meta)
    return f"""<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="{ANDROID_NS}"
    package={quoteattr(cfg["package"])}
    android:versionCode="{version_code}"
    android:versionName="{version_code}">
  <queries>
    <package android:name={quoteattr(target["package"])} />
  </queries>
  <application
      android:label={quoteattr(cfg["label"])}
      android:icon="@mipmap/ic_launcher"
      android:allowBackup="false">
    <activity
        android:name="remote.launcher.Launch"
        android:exported="true"
        android:excludeFromRecents="true"
        android:noHistory="true"
        android:taskAffinity=""
        android:theme="@android:style/Theme.NoDisplay">
      <intent-filter>
        <action android:name="android.intent.action.MAIN" />
        <category android:name="android.intent.category.LAUNCHER" />
      </intent-filter>
{meta_xml}
    </activity>
  </application>
</manifest>
"""


def write_resources(res, icon, background):
    """Adaptive icon: ICON is the visible square; the launcher masks it."""
    os.makedirs(f"{res}/drawable-nodpi")
    os.makedirs(f"{res}/drawable")
    os.makedirs(f"{res}/mipmap-anydpi-v26")
    os.makedirs(f"{res}/values")
    shutil.copy(icon, f"{res}/drawable-nodpi/launcher_icon.png")
    # The visible part of an adaptive icon is the inner 72 of 108 units
    with open(f"{res}/drawable/launcher_foreground.xml", "w") as fh:
        fh.write(f"""<?xml version="1.0" encoding="utf-8"?>
<inset xmlns:android="{ANDROID_NS}"
    android:drawable="@drawable/launcher_icon"
    android:inset="16.667%" />
""")
    with open(f"{res}/mipmap-anydpi-v26/ic_launcher.xml", "w") as fh:
        fh.write(f"""<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="{ANDROID_NS}">
  <background android:drawable="@color/launcher_background" />
  <foreground android:drawable="@drawable/launcher_foreground" />
  <monochrome android:drawable="@drawable/launcher_foreground" />
</adaptive-icon>
""")
    with open(f"{res}/values/colors.xml", "w") as fh:
        fh.write(f"""<?xml version="1.0" encoding="utf-8"?>
<resources>
  <color name="launcher_background">{background}</color>
</resources>
""")


def run(*cmd):
    subprocess.run(cmd, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--config", required=True, help="JSON config file")
    parser.add_argument("--icon", required=True,
                        help="square PNG: the icon as it should look")
    parser.add_argument("--background", default="#FFFFFF",
                        help="icon background colour (default white)")
    parser.add_argument("--key", required=True, help="signing key (PKCS#8 DER)")
    parser.add_argument("--cert", required=True, help="signing certificate (PEM)")
    parser.add_argument("--version-code", type=int, default=1)
    parser.add_argument("-o", "--output", required=True)
    args = parser.parse_args()

    with open(args.config, encoding="utf-8") as fh:
        cfg = json.load(fh)
    android_jar = os.environ["ANDROID_JAR"]
    dex = os.environ["LAUNCHER_DEX"]

    with tempfile.TemporaryDirectory() as tmp:
        res = f"{tmp}/res"
        write_resources(res, args.icon, args.background)
        with open(f"{tmp}/AndroidManifest.xml", "w", encoding="utf-8") as fh:
            fh.write(manifest(cfg, args.version_code))
        os.chmod(f"{tmp}/AndroidManifest.xml", 0o600)

        run("aapt2", "compile", "--dir", res, "-o", f"{tmp}/res.zip")
        run("aapt2", "link", "-I", android_jar,
            "--manifest", f"{tmp}/AndroidManifest.xml",
            "--min-sdk-version", "26", "--target-sdk-version", "36",
            "-o", f"{tmp}/unaligned.apk", f"{tmp}/res.zip")
        with zipfile.ZipFile(f"{tmp}/unaligned.apk", "a") as apk:
            # Nix store files date from 1970, which zip cannot store
            with open(dex, "rb") as fh:
                info = zipfile.ZipInfo("classes.dex", date_time=(1980, 1, 1, 0, 0, 0))
                info.compress_type = zipfile.ZIP_DEFLATED
                apk.writestr(info, fh.read())
        run("zipalign", "-f", "-p", "4", f"{tmp}/unaligned.apk", f"{tmp}/aligned.apk")
        run("apksigner", "sign", "--key", args.key, "--cert", args.cert,
            "--out", args.output, f"{tmp}/aligned.apk")
    print(f"built {args.output}", file=sys.stderr)


if __name__ == "__main__":
    main()
