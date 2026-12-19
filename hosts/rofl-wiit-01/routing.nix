# Routing peer: forwards what arrives from NetBird into the WIIT VPN.
# The routes themselves (which networks, for whom) are configured in the
# NetBird management, not here.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  nbInterface = config.services.netbird.clients.netbird-io.interface;
  vpnInterface = "ovpn-wiit";

  masquerade = pkgs.writeText "wiit-masquerade.nft" ''
    table ip wiit-masquerade
    delete table ip wiit-masquerade

    table ip wiit-masquerade {
      chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        iifname "${nbInterface}" oifname "${vpnInterface}" masquerade
      }
    }
  '';
in
{
  boot.kernel.sysctl."net.ipv4.ip_forward" = 1;

  # Traffic enters on the NetBird interface and leaves on the VPN's: with the
  # strict filter the replies of asymmetrically routed flows get dropped.
  networking.firewall.checkReversePath = lib.mkDefault "loose";

  # Masquerade NetBird -> VPN (the edge networks do not know the overlay
  # range). networking.nat only handles one external interface and that is
  # the uplink, so this is a table of its own, loaded when the VPN is up.
  systemd.services.wiit-masquerade = {
    description = "Masquerade NetBird traffic leaving through the WIIT VPN";
    wantedBy = [ "multi-user.target" ];
    bindsTo = [ "openvpn-wiit.service" ];
    after = [ "openvpn-wiit.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${lib.getExe pkgs.nftables} -f ${masquerade}";
      ExecStop = "${lib.getExe pkgs.nftables} delete table ip wiit-masquerade";
    };
  };
}
