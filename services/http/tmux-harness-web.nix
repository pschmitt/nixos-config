# Public entry for the tmux-harness web UI (services/tmux-harness-web.nix):
# tmux.<main domain> through the load balancer, passed on over the mesh to fnuc,
# or to rofl-wiit-01 while the web UI of fnuc is away. No Kanidm gate here: the
# web UI signs people in with Kanidm itself (OIDC client tmux-harness, group
# tmux-harness-users). Identical on every load-balancer backend.
{ config, lib, ... }:
let
  backendPort = config.services.lb-backend.port;
  name = "tmux.${config.domains.main}";
  gateway = host: "tmux.${host}.${config.domains.netbird}:443";

  vhost = {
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
        # Both have it on their certificates
        proxy_ssl_name ${name};
        proxy_connect_timeout 2s;
        # 504: nginx there did not reach the gateway behind it. A POST that was
        # sent is not repeated; the page asks whether it arrived.
        proxy_next_upstream error timeout http_504;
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
    # Only NetBird: with Tailscale names as further backups, nginx would take
    # turns between the two hosts.
    upstreams.tmux_harness_mesh.servers = {
      ${gateway "fnuc"} = {
        max_fails = 1;
        fail_timeout = "5s";
      };
      ${gateway "rofl-wiit-01"}.backup = true;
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
        inherit (config.services.lb-backend) listen;
      };
    };
  };
}
