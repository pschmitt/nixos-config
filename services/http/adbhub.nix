# Public entry for adbhub (hosts/fnuc/adbhub.nix): adb.<main domain> through
# the load balancer, passed on to fnuc over the mesh. No Kanidm gate here:
# adbhub signs people in with Kanidm itself (OIDC client adbhub, group
# adbhub-users). Identical on every load-balancer backend.
{ config, lib, ... }:
let
  inherit (config.services.ha-ingress) backendPort;
  name = "adb.${config.domains.main}";
  # fnuc's vhost answers to its mesh names too, all on one certificate.
  upstreamName = "adb.fnuc.${config.domains.netbird}";

  vhost.locations."/" = {
    proxyPass = "https://adbhub_mesh";
    proxyWebsockets = true;
    recommendedProxySettings = false;
    extraConfig = ''
      proxy_set_header Host $host;
      proxy_set_header X-Real-IP $remote_addr;
      proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      proxy_set_header X-Forwarded-Proto https;
      proxy_ssl_server_name on;
      proxy_ssl_name ${upstreamName};
      proxy_connect_timeout 3s;
      # Scrcpy video/control streams, shells and SSE are long-lived.
      proxy_read_timeout 1h;
      proxy_send_timeout 1h;
      proxy_buffering off;
      proxy_request_buffering off;
      client_max_body_size 0;
    '';
  };
in
{
  imports = [ ../../modules/ha-ingress.nix ];

  services.ha-ingress.hostnames = lib.optionals (backendPort != null) [ name ];

  services.nginx = {
    upstreams.adbhub_mesh.servers = {
      "${upstreamName}:443" = { };
      "adb.fnuc.${config.domains.tailscale}:443".backup = true;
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
