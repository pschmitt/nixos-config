{
  # fnuc's adb-proxy falls back to Wi-Fi ADB when the USB link is down;
  # Android closes that port on every reboot.
  nixpp.adbTcpPort = 5555;
}
