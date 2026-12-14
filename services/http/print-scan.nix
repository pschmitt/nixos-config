# Public entry for print-scan-web (the page on fnuc, services/print-scan-web.nix):
# print./scan./office.<main domain> through the load balancer, behind the
# Kanidm gate (office-users), passed on to fnuc over the mesh. At home the
# router resolves the same names to fnuc itself, where the LAN and the VPNs
# need no login. Identical on every load-balancer backend.
{ config, lib, ... }:
let
  inherit (config.services.ha-ingress) backendPort;
  names = map (n: "${n}.${config.domains.main}") [
    "print"
    "scan"
    "office"
  ];
  primary = builtins.head names;
  aliases = builtins.tail names;
  # fnuc's vhost answers to its mesh names too, all on one certificate.
  upstreamName = "print.fnuc.${config.domains.netbird}";

  vhost = {
    sso = {
      enable = true;
      kanidmGroup = "office-users";
      displayName = "Drucken & Scannen";
    };
    locations."/" = {
      proxyPass = "https://print_scan_mesh";
      recommendedProxySettings = false;
      extraConfig = ''
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_ssl_server_name on;
        proxy_ssl_name ${upstreamName};
        proxy_connect_timeout 3s;
        # Scans wait for the scanner, OCR takes a while (?wait=1).
        proxy_read_timeout 900s;
        client_max_body_size 60m;
        proxy_request_buffering on;
      '';
    };
  };
in
{
  imports = [ ../../modules/ha-ingress.nix ];

  services.ha-ingress.hostnames = lib.optionals (backendPort != null) names;

  services.nginx = {
    upstreams.print_scan_mesh.servers = {
      "${upstreamName}:443" = { };
      "print.fnuc.${config.domains.tailscale}:443".backup = true;
    };

    virtualHosts = {
      ${primary} = vhost // {
        serverAliases = aliases;
        enableACME = true;
        forceSSL = true;
      };
    }
    // lib.optionalAttrs (backendPort != null) {
      "ha-ingress-${primary}" = vhost // {
        serverName = primary;
        serverAliases = aliases;
        useACMEHost = primary;
        onlySSL = true;
        listen = [
          {
            addr = "0.0.0.0";
            port = backendPort;
            ssl = true;
          }
        ];
      };
    };
  };
}
