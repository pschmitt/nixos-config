{ lib, ... }:
{
  # The whole point of this host: keep the WIIT VPN up. The shared module
  # (profiles/features/work/vpn/openvpn.nix) leaves it to be started by hand
  # and rebuilds the one-time password on every (re)start.
  services.openvpn.servers.wiit.autoStart = lib.mkForce true;

  systemd.services.openvpn-wiit.serviceConfig = {
    Restart = "always";
    RestartSec = 30;
  };
}
