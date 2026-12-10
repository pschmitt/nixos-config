{ pkgs, ... }:
let
  # Approves a pending Trade Republic web login in the TR app; Home Assistant's
  # traderepublic integration runs it with the PINs on stdin.
  tr-approve-login = pkgs.writeShellApplication {
    name = "tr-approve-login";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
    ];
    # su comes from the user's profile, on sshd's PATH.
    text = builtins.readFile ./scripts/tr-approve-login.sh;
  };

  # Home Assistant's SSH key (hass-fnuc in modules/main-user.nix).
  hassKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKtJvOe/V+obZ1lS2L/qUAUVDUSFapVKin07BUZSHAU7";
in
{
  # Home Assistant may run nothing on the tablet but the approval.
  nixpp.sshd.extraAuthorizedKeys = [
    ''command="${tr-approve-login}/bin/tr-approve-login",restrict ${hassKey}''
  ];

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
