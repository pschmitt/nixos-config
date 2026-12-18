{ pkgs, ... }:
{
  # Bluetooth and firmware bridge for the YourOwnWeigh scale server.
  # Run `yow-bridge` as the normal user, never as root.
  environment.systemPackages = [ pkgs.yow-bridge ];

  hardware.bluetooth.enable = true;

  # The WBS06 has a dual-mode radio, and BlueZ can pick Classic even after a BLE
  # scan. The bridge selects LE explicitly, which needs the experimental D-Bus
  # APIs (`Experimental = true` in /etc/bluetooth/main.conf).
  hardware.bluetooth.settings.General.Experimental = true;
}
