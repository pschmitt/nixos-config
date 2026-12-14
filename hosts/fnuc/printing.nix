# fnuc is the print server: its bro queue switches the printer on through
# Home Assistant for every job, and it shares the queue with the home LAN
# (AirPrint/IPP Everywhere for phones) and the NetBird and Tailscale peers
# (the laptops, phones away from home). Mail to print@ prints too, and
# print.<main domain> (print-scan-web) prints, scans and copies from a phone.
{ config, ... }:
let
  lan = "hass-br0";
  netbird = config.services.netbird.clients.netbird-io.interface;
  tailscale = config.services.tailscale.interfaceName;
in
{
  imports = [
    ../../services/print-by-mail.nix
    ../../services/print-scan-web.nix
  ];

  services = {
    printByMail.enable = true;
    printScanWeb.enable = true;

    printing = {
      homePrinter = {
        autoPower.enable = true;
        share = true;
      };
      # The VPNs are point-to-point links: not part of @LOCAL.
      allowFrom = [
        "localhost"
        "@IF(${lan})"
        "@IF(${netbird})"
        "@IF(${tailscale})"
      ];
    };

    # mDNS only on the LAN.
    avahi.settings.server.allow-interfaces = [ lan ];
  };

  # NetBird and Tailscale are trusted interfaces already.
  networking.firewall.interfaces.${lan}.allowedTCPPorts = [ 631 ];
}
