# Laptops join foreign networks: refuse everything that is not opened. The mesh
# interfaces, docker0 and waydroid0 are trusted (Syncthing needs no more), and
# SSH, mosh and mDNS open their own ports (see the modules that own them).
{ config, lib, ... }:
let
  inherit (config.networking) homeLan;

  accept = match: "iptables -w -A nixos-fw ${match} -j nixos-fw-accept";
in
{
  assertions = [
    {
      assertion = config.networking.firewall.backend == "iptables";
      message = "The laptop firewall rules are written for the iptables backend.";
    }
  ];

  networking.firewall = {
    enable = true;

    # DHCP for the shared NetworkManager profiles (Hotspot, DHCP Server): its
    # nftables backend sets up forwarding only.
    allowedUDPPorts = [ 67 ];

    extraCommands = lib.concatLines (
      # DNS for the clients of those profiles, in the range NetworkManager uses.
      map accept [
        "-s 10.42.0.0/16 -p udp --dport 53"
        "-s 10.42.0.0/16 -p tcp --dport 53"
      ]
      # Orbiscreen's stream (HTTP, UDP, HTTPS/WebTransport) for tablets at home.
      # Its HTTP port is cleartext, so nowhere else.
      ++ lib.optionals (homeLan.cidr != null) (
        map accept [
          "-s ${homeLan.cidr} -p tcp -m multiport --dports 8788,8790"
          "-s ${homeLan.cidr} -p udp -m multiport --dports 8789,8790"
        ]
      )
      # Rygel shows Home Assistant what is playing (UPnP): SSDP, and an HTTP port
      # the kernel picks.
      ++ lib.optionals (homeLan.homeAssistant != null) (
        map accept [
          "-s ${homeLan.homeAssistant} -p udp --dport 1900"
          "-s ${homeLan.homeAssistant} -p tcp --dport 32768:60999"
        ]
      )
    );
  };
}
