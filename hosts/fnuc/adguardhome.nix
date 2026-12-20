# Second AdGuard Home for the LAN, next to the one on the router. The router's
# dnsmasq asks both (they filter alike, so it does not matter which answers),
# and keeps filtering when the router's instance is down. Reachable from the
# home LAN only; its own upstreams are encrypted (DoH).
# Keep the blocklists and rewrites in step with the router's
# (ansible-stuff: roles/openwrt_adguardhome, host_vars/turris.yaml).
{ config, lib, ... }:
let
  dnsPort = 15353;
  inherit (config.networking.homeLan) cidr gateway;
  # The pages answer at home without a login (services/print-scan-web.nix,
  # hosts/fnuc/postamt.nix):
  # at home these names point at this host, by its DHCP name on the router.
  lanRewrites = lib.concatMap (name: [
    "||${name}^$dnstype=A,dnsrewrite=NOERROR;CNAME;${config.networking.hostName}.lan"
    "||${name}^$dnstype=AAAA,dnsrewrite=NOERROR;;"
  ]) (config.services.printScanWeb.hostNames ++ [ "postamt.${config.domains.main}" ]);
in
{
  services.adguardhome = {
    enable = true;
    # The web interface only on loopback (ssh -L to look at it).
    host = "127.0.0.1";
    port = 3053;
    mutableSettings = false;
    settings = {
      dns = {
        bind_hosts = [ "0.0.0.0" ];
        port = dnsPort;
        upstream_dns = [
          "https://dns10.quad9.net/dns-query"
          "https://cloudflare-dns.com/dns-query"
          "https://dns.google/dns-query"
        ]
        # Local names stay with the router.
        ++ lib.optional (gateway != null) "[/lan/]${gateway}";
        upstream_mode = "parallel";
        bootstrap_dns = [
          "9.9.9.10"
          "149.112.112.10"
        ];
        fallback_dns = lib.optional (gateway != null) gateway;
        refuse_any = true;
        ratelimit = 0;
      };
      filtering = {
        protection_enabled = true;
        filtering_enabled = true;
        filters_update_interval = 24;
      };
      filters =
        lib.imap1
          (id: f: {
            inherit id;
            inherit (f) name url;
            enabled = true;
          })
          [
            {
              name = "AdGuard DNS filter";
              url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt";
            }
            {
              name = "AdAway Default Blocklist";
              url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_2.txt";
            }
            {
              name = "Annoyances: Mobile App";
              url = "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_20_Annoyances_MobileApp/filter.txt";
            }
            {
              name = "Mobile Filter";
              url = "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_11_Mobile/filter.txt";
            }
            {
              name = "HaGeZi's Normal Blocklist";
              url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_34.txt";
            }
          ];
      user_rules = [ "|git.wiit.one^$dnstype=AAAA,dnsrewrite=NOERROR;;" ] ++ lanRewrites;
      # Queries come from the router's dnsmasq, so per-client logs say nothing.
      querylog.enabled = false;
    };
  };

  # The router asks from its own LAN address, not the gateway address, so
  # let in the home LAN (from the LAN bridge).
  networking.firewall.extraInputRules = lib.mkIf (cidr != null) ''
    iifname "hass-br0" ip saddr ${cidr} meta l4proto { tcp, udp } th dport ${toString dnsPort} accept
  '';
}
