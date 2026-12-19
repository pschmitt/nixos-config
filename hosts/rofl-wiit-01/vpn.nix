{
  lib,
  pkgs,
  ...
}:
let
  vpnInterface = "ovpn-wiit";

  # Up means: the unit is running, OpenVPN reports a completed handshake (it
  # resets the status text while reconnecting after a ping-restart) and the
  # tunnel device exists.
  wiitVpnStatus = pkgs.writeShellApplication {
    name = "wiit-vpn-status";
    runtimeInputs = [
      pkgs.gnugrep
      pkgs.iproute2
      pkgs.systemd
    ];
    text = ''
      systemctl is-active --quiet openvpn-wiit.service
      systemctl show openvpn-wiit.service --property=StatusText --value \
        | grep -qx "Initialization Sequence Completed"
      ip link show dev ${vpnInterface} > /dev/null
    '';
  };
in
{
  # The whole point of this host: keep the WIIT VPN up. The shared module
  # (profiles/features/work/vpn/openvpn.nix) leaves it to be started by hand
  # and rebuilds the one-time password on every (re)start.
  services.openvpn.servers.wiit.autoStart = lib.mkForce true;

  systemd.services.openvpn-wiit.serviceConfig = {
    Restart = "always";
    RestartSec = 30;
  };

  services.monit.checks."wiit vpn" = {
    type = "program";
    path = lib.getExe wiitVpnStatus;
    group = [
      "network"
      "vpn"
    ];
    restartUnit = "openvpn-wiit.service";
    # NOTE: Program checks run async (see services/monit/netbird.nix), and a
    # ping-restart takes a minute or so: wait for 3 cycles before restarting.
    conditions = ''
      if status != 0 for 3 cycles then restart
      # recovery
      else if succeeded then exec "${pkgs.coreutils}/bin/true"

      if 5 restarts within 15 cycles then alert
    '';
  };
}
