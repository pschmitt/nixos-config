{
  config,
  lib,
  pkgs,
  ...
}:
# Public entry points for the Home Assistant instances, identical on every
# host that imports this module, so the OpenStack load balancer can send them
# to whichever backend is up. Each host reaches HA over both meshes (Netbird
# and Tailscale); the main instance falls back to the Nabu Casa relay.
let
  inherit (config.services.ha-ingress) backendPort;
  mainDomain = config.domains.main;

  # The Nabu Casa remote-UI hostname is a per-instance secret (its UUID
  # subdomain grants direct access to this HA instance), so it's injected at
  # activation time via sops rather than baked into the Nix store -- see
  # sops.templates."nginx/nabu-casa-hass.conf" below. Referenced only as the
  # nginx variable $nabu_casa_hass_host, never as a literal string here.
  nabuCasaHostVar = "$nabu_casa_hass_host";
  nabuCasaInclude = "include ${config.sops.templates."nginx/nabu-casa-hass.conf".path};";

  # Common headers for every tier (each sets its own Host on top).
  haProxyHeaders = ''
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto https;
    proxy_set_header X-Forwarded-Host $host;
  '';

  haMeshProxy =
    {
      upstream,
      fallback ? null,
      readTimeout ? "60s",
    }:
    {
      proxyWebsockets = true;
      recommendedProxySettings = false;
      extraConfig = ''
        proxy_pass http://${upstream};
        proxy_set_header Host $host;
        ${haProxyHeaders}
        proxy_connect_timeout 2s;
        proxy_read_timeout ${readTimeout};
        proxy_buffering off;
        ${lib.optionalString (fallback != null) "error_page 502 503 504 = ${fallback};"}
      '';
    };

  haRelayProxy = readTimeout: {
    proxyPass = "https://${nabuCasaHostVar}";
    proxyWebsockets = true;
    recommendedProxySettings = false;
    extraConfig = ''
      resolver 1.1.1.1 9.9.9.9 valid=300s;
      proxy_set_header Host ${nabuCasaHostVar};
      ${haProxyHeaders}
      proxy_ssl_server_name on;
      proxy_ssl_name ${nabuCasaHostVar};
      proxy_connect_timeout 3s;
      proxy_read_timeout ${readTimeout};
      proxy_buffering off;
    '';
  };

  aliasesOf =
    name:
    map (prefix: "${prefix}.${lib.removePrefix "hass." name}") [
      "ha"
      "homeassistant"
      "home-assistant"
    ];

  sites = {
    # Reach HA straight over the mesh first instead of always going out to
    # the Nabu Casa remote-UI relay. The mesh tier (hass_mesh upstream) is
    # actively health-checked, so a downed peer is already known before a
    # request arrives; Nabu Casa is the last-resort tier, reached via a
    # per-request error_page fallback (bounded timeout) since it can't join
    # the same upstream -- it needs HTTPS plus a different Host/SNI, which
    # one nginx upstream can't mix with the mesh's plain-HTTP servers (see
    # 2026-09-19: Nabu Casa silently black-holes at the TLS layer instead of
    # erring when HA's cloud tunnel is down, which is what this guards
    # against).
    "hass.${mainDomain}" = {
      # Set this before the location's generated $nix_proxy_target rewrite.
      extraConfig = nabuCasaInclude;
      # Keep ordinary HTTP reads bounded, while allowing quiet WebSockets.
      locations = {
        "/" = haMeshProxy {
          upstream = "hass_mesh";
          fallback = "@hass_nabucasa";
        };
        "= /api/websocket" = haMeshProxy {
          upstream = "hass_mesh";
          fallback = "@hass_nabucasa_websocket";
          readTimeout = "3600s";
        };
        "@hass_nabucasa" = haRelayProxy "60s";
        "@hass_nabucasa_websocket" = haRelayProxy "3600s";
      };
    };

    "hass.ber.schmi.tt" = {
      extraConfig = nabuCasaInclude;
      locations = {
        "/" = haRelayProxy "60s";
        "= /api/websocket" = haRelayProxy "3600s";
      };
    };

    # The separate "dieppe" HA instance has no Nabu Casa (or other) fallback
    # tier: a request just gets a 502 if both mesh peers are down.
    "hass.dieppe.schmi.tt".locations = {
      "/" = haMeshProxy { upstream = "hass_dieppe_mesh"; };
      "= /api/websocket" = haMeshProxy {
        upstream = "hass_dieppe_mesh";
        readTimeout = "3600s";
      };
    };
  };

  # Real active health checks for the mesh upstreams -- periodic probes that
  # mark a server down independently of live traffic -- since stock nginx
  # open source has none.
  meshCheck = ''
    check interval=5000 rise=2 fall=2 timeout=2000 type=http;
    check_http_send "GET / HTTP/1.0\r\nConnection: close\r\n\r\n";
    check_http_expect_alive http_2xx http_3xx;
  '';
in
{
  imports = [ ../../modules/ha-ingress.nix ];

  sops.secrets."nabu-casa/hass-relay-host" = config.sops.mkHostSecret {
    owner = config.services.nginx.user;
  };

  # Keeps the Nabu Casa remote-UI hostname out of the world-readable Nix
  # store: nginx picks it up as $nabu_casa_hass_host via `include`,
  # decrypted only into /run at activation.
  sops.templates."nginx/nabu-casa-hass.conf" = {
    owner = config.services.nginx.user;
    content = ''
      set $nabu_casa_hass_host "${config.sops.placeholder."nabu-casa/hass-relay-host"}";
    '';
  };

  services.ha-ingress.hostnames = lib.optionals (backendPort != null) (
    lib.concatMap (name: [ name ] ++ aliasesOf name) (lib.attrNames sites)
  );

  services.nginx = {
    additionalModules = [ pkgs.nginxModules.upstream-check ];

    upstreams = {
      # Prefer Netbird: Tailscale can select HA's LAN endpoint over a Netbird
      # subnet route, nesting the tunnels and slowing bulk transfers. Keep
      # Tailscale as the actively checked backup.
      hass_mesh = {
        servers = {
          "ha.${config.domains.netbird}:8123" = { };
          "ha.${config.domains.tailscale}:8123".backup = true;
        };
        extraConfig = meshCheck;
      };
      hass_dieppe_mesh = {
        servers = {
          "homeassistant-dieppe.${config.domains.tailnet}:8123" = { };
          "homeassistant-dieppe.${config.domains.netbird}:8123".backup = true;
        };
        extraConfig = meshCheck;
      };
    };

    virtualHosts = lib.mkMerge (
      lib.mapAttrsToList (
        name: vhost:
        {
          ${name} = vhost // {
            serverAliases = aliasesOf name;
            enableACME = true;
            forceSSL = true;
          };
        }
        // lib.optionalAttrs (backendPort != null) {
          "ha-ingress-${name}" = vhost // {
            serverName = name;
            serverAliases = aliasesOf name;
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
        }
      ) sites
    );
  };
}
