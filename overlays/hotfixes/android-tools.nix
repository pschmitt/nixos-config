{ prev }:
{
  # Since 37, the adb server looks at a USB device only on a udev bind event
  # (older ones rescanned every second). A transport that dies while the device
  # stays enumerated, as zf10's does about 10 s into its boot, never came back
  # until the cable was replugged. Rescan for a minute after a handle closes.
  # Local fix, not reported upstream yet. Remove when adb reattaches such a
  # device by itself. To test, unbind the interface under the server
  # (echo <port>:1.0 > /sys/bus/usb/drivers/usbfs/unbind): the device must be
  # back in `adb devices` within seconds.
  # Last reviewed 2026-12-23 against nixpkgs 23bf3288d87fd6d46b0f2ef6e7050b770839f5d6.
  android-tools = prev.android-tools.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      ../patches/android-tools/usb-rescan-after-close.patch
    ];
  });
}
