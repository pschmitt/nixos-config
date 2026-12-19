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

  # The WIIT VPN allows a single session per account. A workstation can take it
  # over (wiit::vpnctl stops this unit and unmonitors the monit check), and if
  # nobody hands it back this host would stay without a VPN. Reclaim it every
  # night: restart the unit (this kicks whoever holds the session) and re-arm
  # the monit check.
  wiitVpnReclaim = pkgs.writeShellApplication {
    name = "wiit-vpn-reclaim";
    runtimeInputs = [
      pkgs.monit
      pkgs.systemd
    ];
    text = ''
      systemctl stop wiit-vpn-remonitor.timer
      systemctl restart openvpn-wiit.service
      monit monitor "wiit vpn"
    '';
  };
in
{
  # The whole point of this host: keep the WIIT VPN up. The shared module
  # (profiles/features/work/vpn/openvpn.nix) leaves it to be started by hand
  # and rebuilds the one-time password on every (re)start.
  services.openvpn.servers.wiit.autoStart = lib.mkForce true;

  systemd = {
    services = {
      openvpn-wiit.serviceConfig = {
        Restart = "always";
        RestartSec = 30;
      };

      wiit-vpn-reclaim = {
        description = "Take the WIIT VPN session back from whoever holds it";
        after = [ "monit.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe wiitVpnReclaim;
        };
      };

      # Safety net for a forgotten handback: wiit::vpnctl (on the workstation)
      # starts the timer of the same name when it takes the session over, and
      # stops it on handback. If it fires, the monit check is armed again, and
      # monit restarts the stopped unit (it takes the session back).
      wiit-vpn-remonitor = {
        description = "Re-arm the monit check of the WIIT VPN";
        after = [ "monit.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${lib.getExe pkgs.monit} monitor \"wiit vpn\"";
        };
      };
    };

    timers = {
      wiit-vpn-reclaim = {
        description = "Reclaim the WIIT VPN session at night";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "*-*-* 03:00:00";
          AccuracySec = "1min";
        };
      };

      wiit-vpn-remonitor = {
        description = "Re-arm the monit check of the WIIT VPN 6 hours after a takeover";
        # No wantedBy: wiit::vpnctl starts it on takeover, which starts the countdown
        timerConfig = {
          OnActiveSec = "6h";
          AccuracySec = "1min";
        };
      };
    };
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
