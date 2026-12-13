{
  imports = [ ../../profiles/termuxpp/tr-approve-login.nix ];

  # Fallback ADB route for fnuc's adb-proxy: when neither USB nor Wi-Fi ADB
  # works, adbd (nixpp.adbTcpPort) shows up on fnuc's loopback through a
  # reverse tunnel. The alias (private ssh config) points at fnuc's LAN address: the guest
  # resolves names through public DNS only, and the tablet is always at home.
  nixpp.adbReverseTunnel = {
    enable = true;
    host = "fnuc-adb-tunnel";
    user = "adb-tunnel-mp4";
    remotePort = 15566;
  };
}
