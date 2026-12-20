# Public entry for postamt (hosts/fnuc/postamt.nix): postamt.<main domain>
# through the load balancer, passed on to fnuc over the mesh. No Kanidm gate
# here: postamt signs people in with Kanidm itself (OIDC client postamt,
# group postamt-users). At home the router resolves the name to fnuc itself,
# where the LAN needs no sign-in. The door display stays at home.
# Identical on every load-balancer backend.
{ config, lib, ... }:
let
  backendPort = config.services.lb-backend.port;
  name = "postamt.${config.domains.main}";
  # fnuc's vhost answers to its mesh names too, all on one certificate.
  upstreamName = "postamt.fnuc.${config.domains.netbird}";

  vhost.locations = {
    "/" = {
      proxyPass = "https://postamt_mesh";
      recommendedProxySettings = false;
      extraConfig = ''
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_ssl_server_name on;
        proxy_ssl_name ${upstreamName};
        proxy_connect_timeout 3s;
        # Live updates (server-sent events).
        proxy_buffering off;
        proxy_read_timeout 1h;
      '';
    };
    "~ ^/display".return = "404";
  };
in
{
  imports = [ ../../modules/lb-backend.nix ];

  services.lb-backend.hostnames = lib.optionals (backendPort != null) [ name ];

  services.nginx = {
    upstreams.postamt_mesh.servers = {
      "${upstreamName}:443" = { };
      "postamt.fnuc.${config.domains.tailscale}:443".backup = true;
    };

    virtualHosts = {
      ${name} = vhost // {
        enableACME = true;
        forceSSL = true;
      };
    }
    // lib.optionalAttrs (backendPort != null) {
      "lb-${name}" = vhost // {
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
