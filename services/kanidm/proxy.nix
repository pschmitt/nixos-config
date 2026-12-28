{
  config,
  lib,
  pkgs,
  ...
}:
let
  host = "sso.${config.domains.main}";
  origin = "https://${host}";
  secret = name: config.sops.secrets."kanidm/${name}".path;
  kanidmHost = config.services.kanidm.server.settings.domain;
  backendPort = config.services.lb-backend.port;

  gateway = {
    extraConfig = "access_log off;";
    locations = {
      "/oauth2/" = {
        proxyPass = config.services.oauth2-proxy.httpAddress;
        # Kanidm group claims + OIDC tokens make the Set-Cookie header on
        # /oauth2/callback exceed nginx's default 4k/8k proxy buffer.
        extraConfig = ''
          proxy_buffer_size 128k;
          proxy_buffers 4 256k;
          proxy_busy_buffers_size 256k;
        '';
      };
      # All gated apps are listed as tiles on Kanidm's own /ui/apps page
      # (services.kanidm.portalApps in ./default.nix).
      "= /".return = "302 ${config.services.kanidm.server.settings.origin}/ui/apps";
    };
  };
in
{
  sops.secrets = {
    "kanidm/proxy-client-secret" = config.sops.mkHostSecret { };
    "kanidm/proxy-cookie-secret" = config.sops.mkHostSecret { };
  };

  security.acme.certs.${host}.group = config.services.nginx.group;

  systemd.services.oauth2-proxy = {
    after = [ "kanidm.service" ];
    wants = [ "kanidm.service" ];
  };

  services = {
    oauth2-proxy = {
      enable = true;
      provider = "oidc";
      oidcIssuerUrl = "${config.services.kanidm.server.settings.origin}/oauth2/openid/nginx-proxy";
      clientID = "nginx-proxy";
      clientSecretFile = secret "proxy-client-secret";
      redirectURL = "${origin}/oauth2/callback";
      scope = "openid profile email groups_name";
      upstream = "static://404";
      email.domains = [ "*" ];
      passBasicAuth = false;
      setXauthrequest = true;
      reverseProxy = true;
      trustedProxyIP = [ "127.0.0.1" ];
      requestLogging = false;
      cookie = {
        name = "__Secure-kanidm_sso";
        domain = ".${config.domains.main}";
        secretFile = secret "proxy-cookie-secret";
        # As long as the Kanidm session itself (sessionSeconds in ./default.nix).
        expire = "120h";
      };
      extraConfig = {
        code-challenge-method = "S256";
        cookie-samesite = "lax";
        skip-provider-button = true;
        whitelist-domain = [ ".${config.domains.main}" ];
      };
    };

    lb-backend.hostnames = lib.optional (backendPort != null) host;

    # Like Kanidm's own vhost: a standby without public ingress serves the
    # gateway on the load balancer port only.
    nginx.virtualHosts =
      lib.optionalAttrs config.services.kanidm.ingress.public {
        ${host} = gateway // {
          useACMEHost = host;
          forceSSL = true;
        };
      }
      // lib.optionalAttrs (backendPort != null) {
        # The load balancer forwards TLS by SNI to this port on both servers.
        lb-sso = gateway // {
          serverName = host;
          useACMEHost = host;
          onlySSL = true;
          inherit (config.services.lb-backend) listen;
        };
        # The load balancer's health check (no SNI) lands on Kanidm's backend
        # vhost: fail it when this gateway is down too, so both fail over.
        lb-kanidm.locations."= /status" = {
          proxyPass = "https://${config.services.kanidm.server.settings.bindaddress}";
          recommendedProxySettings = false;
          extraConfig = ''
            auth_request /internal/gateway-ping;
            proxy_set_header Host ${kanidmHost};
            proxy_ssl_name ${kanidmHost};
            proxy_ssl_server_name on;
            # Same upstream (and TLS session cache) as the verified Kanidm
            # locations: an unverified session from here would be resumed
            # there and fail with "unable to get local issuer certificate".
            proxy_ssl_verify on;
            proxy_ssl_verify_depth 4;
            proxy_ssl_trusted_certificate ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt;
          '';
        };
        lb-kanidm.locations."= /internal/gateway-ping" = {
          proxyPass = "${config.services.oauth2-proxy.httpAddress}/ping";
          recommendedProxySettings = false;
          extraConfig = "internal;";
        };
      };
  };
}
