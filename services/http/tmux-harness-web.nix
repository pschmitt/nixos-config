# Public entry for the tmux-harness web UI (services/tmux-harness-web.nix):
# tmux.<main domain> through the load balancer, passed on over the mesh to fnuc,
# or to rofl-wiit-01 while the web UI of fnuc is away. Each of them is asked over
# NetBird, and over Tailscale when that fails, before the next one is. No Kanidm gate here: the
# web UI signs people in with Kanidm itself (OIDC client tmux-harness, group
# tmux-harness-users). Identical on every load-balancer backend.
{ config, lib, ... }:
let
  backendPort = config.services.lb-backend.port;
  name = "tmux.${config.domains.main}";
  # The preferred one first
  gateways = [
    "fnuc"
    "rofl-wiit-01"
  ];
  # nginx has two ranks of upstream servers, and this takes four: so each gateway
  # is a server of its own on a socket, which knows the two ways there.
  socketOf = host: "/run/nginx/tmux-harness-${host}.sock";
  upstreamOf = host: "tmux_harness_${lib.replaceStrings [ "-" ] [ "_" ] host}";

  longLived = ''
    # Live conversations stay open.
    proxy_read_timeout 1h;
    proxy_send_timeout 1h;
    proxy_buffering off;
  '';

  waysTo = host: {
    serverName = name;
    listen = [ { addr = "unix:${socketOf host}"; } ];
    locations."/" = {
      proxyPass = "https://${upstreamOf host}";
      proxyWebsockets = true;
      recommendedProxySettings = false;
      # The other headers are as the vhost below set them
      extraConfig = ''
        proxy_set_header Host $host;
        proxy_ssl_server_name on;
        # Both gateways have it on their certificates
        proxy_ssl_name ${name};
        proxy_connect_timeout 2s;
        proxy_next_upstream error timeout;
        # Neither way goes there
        error_page 502 504 =504 /gone;
        ${longLived}
      '';
    };
    locations."= /gone" = {
      return = "504";
      extraConfig = "internal;";
    };
  };

  vhost = {
    locations."/" = {
      proxyPass = "http://tmux_harness_mesh";
      proxyWebsockets = true;
      recommendedProxySettings = false;
      extraConfig = ''
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        # 504: no way to that host, or nginx there did not reach the gateway behind
        # it. A POST that was sent is not repeated; the page asks whether it arrived.
        proxy_next_upstream error timeout http_504;
        ${longLived}
      '';
    };
  };
in
{
  imports = [ ../../modules/lb-backend.nix ];

  services.lb-backend.hostnames = lib.optionals (backendPort != null) [ name ];

  services.nginx = {
    upstreams = {
      tmux_harness_mesh.servers = {
        "unix:${socketOf (lib.head gateways)}" = {
          max_fails = 1;
          fail_timeout = "5s";
        };
      }
      // lib.genAttrs (map (host: "unix:${socketOf host}") (lib.tail gateways)) (_: {
        backup = true;
      });
    }
    // lib.listToAttrs (
      map (
        host:
        lib.nameValuePair (upstreamOf host) {
          servers = {
            "tmux.${host}.${config.domains.netbird}:443" = {
              max_fails = 1;
              fail_timeout = "10s";
            };
            "tmux.${host}.${config.domains.tailscale}:443".backup = true;
          };
        }
      ) gateways
    );

    virtualHosts = {
      ${name} = vhost // {
        enableACME = true;
        forceSSL = true;
      };
    }
    // lib.listToAttrs (map (host: lib.nameValuePair "tmux-harness-${host}" (waysTo host)) gateways)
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
