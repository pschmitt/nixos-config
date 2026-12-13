# fnuc is the print server: its bro queue switches the printer on through
# Home Assistant for every job, and it shares the queue with the home LAN
# (AirPrint/IPP Everywhere for phones) and the NetBird and Tailscale peers
# (the laptops, phones away from home).
{ config, ... }:
let
  lan = "hass-br0";
  netbird = config.services.netbird.clients.netbird-io.interface;
  tailscale = config.services.tailscale.interfaceName;
in
{
  services.printing = {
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

  # NetBird and Tailscale are trusted interfaces already; mDNS only on the LAN.
  networking.firewall.interfaces.${lan}.allowedTCPPorts = [ 631 ];
  services.avahi.settings.server.allow-interfaces = [ lan ];
}
