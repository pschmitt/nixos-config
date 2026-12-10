{
  # The Mi Pad 4's eMMC makes the thorough acceptance check (an offline
  # nixpkgs evaluation among others) take minutes per switch.
  nixpp.lifecycle.thorough = false;

  # fnuc's adb-proxy falls back to Wi-Fi ADB when the USB link is down;
  # Android closes that port on every reboot.
  nixpp.adbTcpPort = 5555;
}
