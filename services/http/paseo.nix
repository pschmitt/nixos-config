# Public entry for the Paseo web UI (hosts/fnuc/paseo.nix): paseo.<main domain>
# through the load balancer, behind the Kanidm gate (paseo-users: whoever
# gets in can run commands as the user), passed on to fnuc over the mesh. Identical on
# every load-balancer backend.
{ config, lib, ... }:
let
  backendPort = config.services.lb-backend.port;
  name = "paseo.${config.domains.main}";
  # fnuc's vhost answers to its mesh names too, all on one certificate.
  upstreamName = "paseo.fnuc.${config.domains.netbird}";

  vhost = {
    sso = {
      enable = true;
      kanidmGroup = "paseo-users";
      displayName = "Paseo";
    };
    locations."/" = {
      proxyPass = "https://paseo_mesh";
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
        # The WebSocket stays open.
        proxy_read_timeout 1h;
        proxy_send_timeout 1h;
        proxy_buffering off;
        client_max_body_size 100m;
      '';
    };
  };
in
{
  imports = [ ../../modules/lb-backend.nix ];

  services.lb-backend.hostnames = lib.optionals (backendPort != null) [ name ];

  services.nginx = {
    upstreams.paseo_mesh.servers = {
      "${upstreamName}:443" = { };
      "paseo.fnuc.${config.domains.tailscale}:443".backup = true;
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
