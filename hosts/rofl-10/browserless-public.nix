{ config, pkgs, ... }:
let
  domain = config.domains.main;
  # The hosts running browser-daemon (services/headless-browsers/browser-daemon.nix).
  browserHosts = [
    "fnuc"
    "rofl-13"
    "rofl-14"
    "rofl-15"
    "rofl-16"
    "rofl-wiit-01"
  ];
  publicHost = host: "browser.${host}.${domain}";
  # Any browser-daemon: fnuc, or a rofl one while fnuc is down.
  anyHost = "browser.${domain}";
  anyMeshHosts = config.domains.meshHosts "browser";

  # NetBird: fnuc's Tailscale path loses packets under load (a 170 KB page
  # took ~3 s instead of ~0.3 s), which made screenshots crawl.
  backendHost = host: "browser.${host}.${config.domains.netbird}";
  # recommendedProxySettings is off on purpose: it would add a second Host
  # header (nginx on the browser host answers 400 to duplicates) and forward
  # the visitor's address, which would make the mesh host's own SSO gate
  # check treat this already-authenticated request as an outside one.
  # X-Forwarded-Host carries the name the browser used (browser-daemon builds
  # its OIDC redirect URI from it): the vhosts send their own name, the
  # loopback hops pass on what browser.${domain} sent them.
  proxy = forwardedHost: host: ''
    proxy_ssl_server_name on;
    proxy_set_header Host ${backendHost host};
    proxy_set_header X-Forwarded-Host ${forwardedHost};
    proxy_set_header X-Forwarded-For "";
    proxy_set_header X-Real-IP "";
    proxy_read_timeout 3600s;
    proxy_send_timeout 3600s;
  '';
  proxyLocation = host: {
    proxyPass = "https://${backendHost host}";
    proxyWebsockets = true;
    recommendedProxySettings = false;
    extraConfig = proxy "$host" host;
  };

  # Public entry to browser-daemon's dashboard and mobile handoff view,
  # for when the user is away from the mesh. The browser hosts (fnuc has no static
  # IP) are not exposed themselves: browser.<host>.${domain} (DNS records in
  # nixos-config-private's tofu) points at this host, which reaches them over the
  # mesh. No SSO gate: the daemon signs people in through Kanidm itself (OIDC)
  # and checks its cluster secret or tokens on every other route.
  vhost = host: {
    # Two labels deep: not covered by the *.${domain} wildcard cert.
    enableACME = true;
    forceSSL = true;
    locations."/" = proxyLocation host;
  };

  # browser.${domain} goes through an upstream so nginx can fail over, but an
  # upstream has one Host header and SNI for all its servers, while each
  # browser host only answers to its own name. Hence a loopback hop per host
  # that sets them, as the vhosts above do.
  hopPort =
    host:
    {
      fnuc = 18081;
      "rofl-13" = 18082;
      "rofl-14" = 18083;
      "rofl-15" = 18084;
      "rofl-16" = 18085;
      "rofl-wiit-01" = 18086;
    }
    .${host};
  hop = host: {
    listen = [
      {
        addr = "127.0.0.1";
        port = hopPort host;
      }
    ];
    locations."/" = proxyLocation host // {
      extraConfig = proxy "$http_x_forwarded_host" host + ''
        proxy_connect_timeout 3s;
      '';
    };
  };
  anyVhost = {
    forceSSL = true;
    locations =
      let
        upstream = extraConfig: {
          proxyPass = "http://browser_daemon";
          proxyWebsockets = true;
          recommendedProxySettings = false;
          extraConfig = ''
            proxy_set_header X-Forwarded-Host $host;
            proxy_next_upstream error timeout http_502 http_503 http_504;
          ''
          + extraConfig;
        };
      in
      {
        "= /api/extension/connect" = upstream ''
          proxy_read_timeout 60s;
          proxy_send_timeout 60s;
        '';
        # A request (or a new CDP connection) that reaches a host just going
        # down is retried on the next one rather than failing.
        "/" = upstream ''
          proxy_next_upstream_tries 3;
          proxy_read_timeout 3600s;
          proxy_send_timeout 3600s;
        '';
      };
  };
in
{
  services.nginx = {
    # Active health checks, so a host that went down is skipped before a
    # request hits it (stock nginx only notices on live traffic).
    additionalModules = [ pkgs.nginxModules.upstream-check ];

    # fnuc first; the rofl hosts only while it is down. Sessions live on the
    # host that created them, so only new ones move: everything that names a
    # session or page (handoff, page sockets) uses the host's own name.
    upstreams.browser_daemon = {
      servers = builtins.listToAttrs (
        map (host: {
          name = "127.0.0.1:${toString (hopPort host)}";
          value = if host == "fnuc" then { } else { backup = true; };
        }) browserHosts
      );
      extraConfig = ''
        check interval=5000 rise=2 fall=2 timeout=5000 type=http;
        check_http_send "GET /health HTTP/1.0\r\nConnection: close\r\n\r\n";
        check_http_expect_alive http_2xx;
      '';
    };

    virtualHosts =
      builtins.listToAttrs (
        map (host: {
          name = publicHost host;
          value = vhost host;
        }) browserHosts
      )
      // builtins.listToAttrs (
        map (host: {
          name = "browser-hop-${host}";
          value = hop host;
        }) browserHosts
      )
      // {
        ${anyHost} = anyVhost // {
          useACMEHost = "wildcard.${domain}";
        };
        # The mesh names are not covered by the wildcard cert (one label deep),
        # so they get their own DNS-01 cert.
        ${builtins.head anyMeshHosts} = anyVhost // {
          serverAliases = builtins.tail anyMeshHosts;
          enableACME = true;
        };
      };
  };

}
