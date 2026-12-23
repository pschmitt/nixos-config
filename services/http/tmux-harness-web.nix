# Public entry for the tmux-harness web UI (hosts/fnuc/tmux-harness-web.nix):
# tmux.<main domain> through the load balancer, behind the Kanidm gate
# (group tmux-harness-users), passed on to fnuc over the mesh, whose vhost
# checks the sign-in again. Identical on every load-balancer backend.
{ config, lib, ... }:
let
  backendPort = config.services.lb-backend.port;
  name = "tmux.${config.domains.main}";
  # fnuc's vhost answers to its mesh names too, all on one certificate.
  upstreamName = "tmux.fnuc.${config.domains.netbird}";

  vhost = {
    sso = {
      enable = true;
      kanidmGroup = "tmux-harness-users";
      displayName = "tmux";
      # It is a shell: no way around the sign-in.
      haIngressBypass = false;
    };
    locations."/" = {
      proxyPass = "https://tmux_harness_mesh";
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
        # Live conversations stay open.
        proxy_read_timeout 1h;
        proxy_send_timeout 1h;
        proxy_buffering off;
      '';
    };
  };
in
{
  imports = [ ../../modules/lb-backend.nix ];

  services.lb-backend.hostnames = lib.optionals (backendPort != null) [ name ];

  services.nginx = {
    upstreams.tmux_harness_mesh.servers = {
      "${upstreamName}:443" = { };
      "tmux.fnuc.${config.domains.tailscale}:443".backup = true;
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
