# Public entry for the maoline dashboard (hosts/fnuc/maoline.nix):
# mao.<main domain> through the load balancer, passed on to fnuc over the
# mesh. No Kanidm gate here: maoline signs people in with Kanidm itself
# (OIDC client maoline). Identical on every load-balancer backend.
{ config, lib, ... }:
let
  inherit (config.services.ha-ingress) backendPort;
  name = "mao.${config.domains.main}";
  # fnuc's vhost answers to its mesh names too, all on one certificate.
  upstreamName = "mao.fnuc.${config.domains.netbird}";

  location = {
    proxyPass = "https://maoline_mesh";
    recommendedProxySettings = false;
    extraConfig = ''
      proxy_set_header Host $host;
      proxy_set_header X-Real-IP $remote_addr;
      proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      proxy_set_header X-Forwarded-Proto https;
      proxy_ssl_server_name on;
      proxy_ssl_name ${upstreamName};
      proxy_connect_timeout 3s;
    '';
  };
  vhost.locations = {
    "/" = location;
    # OCI's push URL carries maoline's push token: keep it out of the log.
    "/push/" = location // {
      extraConfig = location.extraConfig + "access_log off;\n";
    };
  };
in
{
  imports = [ ../../modules/ha-ingress.nix ];

  services.ha-ingress.hostnames = lib.optionals (backendPort != null) [ name ];

  services.nginx = {
    upstreams.maoline_mesh.servers = {
      "${upstreamName}:443" = { };
      "mao.fnuc.${config.domains.tailscale}:443".backup = true;
    };

    virtualHosts = {
      ${name} = vhost // {
        enableACME = true;
        forceSSL = true;
      };
    }
    // lib.optionalAttrs (backendPort != null) {
      "ha-ingress-${name}" = vhost // {
        serverName = name;
        useACMEHost = name;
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
