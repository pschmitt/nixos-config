{ pkgs, ... }:
{
  # Bluetooth and firmware bridge for the YourOwnWeigh scale server.
  # The Withings Body+ uses Classic RFCOMM through BlueZ, which the workstation
  # profile already enables. Run `yow-bridge` as the normal user, never as root.
  environment.systemPackages = [ pkgs.yow-bridge ];
}
