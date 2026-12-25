{
  publicHost,
  buildHost,
  tailnetHost,
}:
{ config, lib, ... }:
let
  cfg = config.services.circus;
  inherit (cfg.settings.server) port;
  faviconLocation = {
    alias = ./favicon.ico;
    sso = false;
  };

  # NetBird and Tailscale (trusted interfaces on the build nodes): the
  # tailnet vhost only answers clients from these ranges.
  tailnetRanges = [
    "100.64.0.0/10"
    "fd7a:115c:a1e0::/48"
    "fd8d:fa54:9081::/48"
  ];

  dashboardLocation = tailnetOnly: methods: uri: {
    proxyPass = "http://127.0.0.1:${toString port}${uri}";
    proxyWebsockets = true;
    recommendedProxySettings = false;
    extraConfig = ''
      proxy_set_header Host ${buildHost};
      proxy_set_header X-Forwarded-Host ${buildHost};
      proxy_set_header X-Forwarded-Proto https;
      proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      proxy_set_header X-Forwarded-Server $hostname;
      proxy_set_header X-Real-IP $remote_addr;
    ''
    + lib.optionalString tailnetOnly ''
      ${lib.concatMapStrings (range: "allow ${range};\n") tailnetRanges}
      deny all;
    ''
    + ''
      limit_except ${methods} { deny all; }
    '';
  };

  # A plain GET of the login page goes straight to Kanidm; everything else on
  # it stays behind the SSO gate. The redirect has its own location because
  # `return` would run before the gate in the same one.
  oidcRedirectUri = "/internal/circus/oidc-login";
  oidcRedirectSnippet = ''
    set $circus_login_mode "$request_method:$arg_error:$arg_local";
    if ($circus_login_mode = "GET::") {
      rewrite ^ ${oidcRedirectUri} last;
    }
  '';
  oidcRedirectLocation = provider: {
    return = "302 /api/v1/auth/oidc/${provider}$is_args$args";
    sso = false;
    extraConfig = "internal;\n";
  };

  redirectTo = url: {
    return = "302 ${url}";
    sso = false;
  };
in
{
  services.nginx.virtualHosts = {
    ${publicHost} = {
      enableACME = true;
      forceSSL = true;
      sso.enable = true;
      locations = {
        "= /favicon.ico" = faviconLocation;
        # The flow cookie is scoped to the host that starts OIDC. Start
        # on the callback host even when following a public dashboard link.
        "= /api/v1/auth/oidc/kanidm" = lib.mkIf ((cfg.settings.oauth.oidc or { }) ? kanidm) {
          return = "302 https://${buildHost}/api/v1/auth/oidc/kanidm$is_args$args";
          sso = false;
        };
        "/" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          proxyWebsockets = true;
          # Circus refuses anonymous requests (401) and signs in through
          # Kanidm itself; only an explicit local login (/login below) stays
          # behind the SSO gate.
          sso = !((cfg.settings.oauth.oidc or { }) ? kanidm-main);
        };
      }
      // lib.optionalAttrs ((cfg.settings.oauth.oidc or { }) ? kanidm-main) {
        "= /login" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          extraConfig = oidcRedirectSnippet;
        };
        "= ${oidcRedirectUri}" = oidcRedirectLocation "kanidm-main";
        "= /api/v1/auth/oidc/kanidm-main" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          sso = false;
        };
        "= /api/v1/auth/oidc/kanidm-main/callback" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          sso = false;
          extraConfig = "access_log off;\n";
        };
      }
      // lib.optionalAttrs cfg.githubWebhook.enable {
        # GitHub cannot log in; Circus checks the HMAC signature.
        "/api/v1/webhooks/" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          sso = false;
        };
        "= /api/v1/webhooks/github" = {
          proxyPass = "http://127.0.0.1:${toString config.services.circus-extras.githubWebhook.port}";
          sso = false;
        };
      };
    };

    ${buildHost} =
      let
        oidc = (config.services.circus.settings.oauth.oidc or { }) ? kanidm;
        login = dashboardLocation false "GET POST" "/login";
        dashboardRoutes = {
          "/" = {
            proxyPass = "http://127.0.0.1:${toString config.services.circus-extras.port}";
            extraConfig = ''
              proxy_buffering off;
              proxy_read_timeout 120s;
            '';
          };
          "= /login" = login;
          "= /builds".return = "302 https://${publicHost}/builds";
        };
      in
      {
        enableACME = true;
        forceSSL = true;
        sso.enable = true;
        locations =
          lib.mapAttrs (_: location: location // lib.optionalAttrs oidc { sso = false; }) (
            dashboardRoutes
            // {
              "= /favicon.ico" = faviconLocation;
            }
            // lib.optionalAttrs oidc {
              "= /api/v1/auth/oidc/kanidm" = dashboardLocation false "GET" "";
              "= /api/v1/auth/oidc/kanidm/callback" =
                let
                  callback = dashboardLocation false "GET" "";
                in
                callback
                // {
                  extraConfig = callback.extraConfig + "access_log off;\n";
                };
            }
          )
          // lib.optionalAttrs oidc {
            # Circus protects dashboard data with its OIDC session. Keep
            # explicit local login and sign-in errors behind the SSO gate.
            "= /login" = login // {
              sso = true;
              extraConfig = login.extraConfig + oidcRedirectSnippet;
            };
            "= ${oidcRedirectUri}" = oidcRedirectLocation "kanidm";
          };
      };

    # Binary cache for agents: tailnet clients only, no SSO (Nix cannot
    # log in). The server only serves paths Circus built or evaluated.
    ${tailnetHost} = {
      # Also in the certificate, which the queue-runner's RPC serves.
      serverAliases = lib.remove tailnetHost (config.domains.meshHosts "circus");
      enableACME = true;
      forceSSL = true;
      sso.enable = true;
      locations = {
        "/" = {
          return = "404";
          sso = false;
        };
        "= /dash" = redirectTo "https://${buildHost}/";
        "= /simple" = redirectTo "https://${buildHost}/";
        "= /builds" = redirectTo "https://${publicHost}/builds";
        "~ \"^/(dash|simple)/project/[0-9a-f-]{36}$\"" = redirectTo "https://${buildHost}$request_uri";
        "~ \"^/build/[0-9a-f-]{36}/log$\"" = redirectTo "https://${buildHost}$request_uri";
        "~ \"^/api/v1/builds/[0-9a-f-]{36}/log/stream$\"" =
          let
            stream = dashboardLocation true "GET" "";
          in
          stream
          // {
            extraConfig = stream.extraConfig + "proxy_buffering off;\n";
          };
      }
      // {
        "/nix-cache/" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          sso = false;
          extraConfig = ''
            ${lib.concatMapStrings (range: "allow ${range};\n") tailnetRanges}
            deny all;
          '';
        };
      }
      // lib.optionalAttrs (cfg.rworkerPool.enable && cfg.hostOutputs.project != null) {
        # Any of the project's jobsets: its hosts are split across several.
        "~ ^/job/${cfg.hostOutputs.project}/[a-z0-9_-]+/hosts\\.[a-z0-9-]+/latest$" = {
          proxyPass = "http://127.0.0.1:${toString config.services.circus-extras.autoscaler.port}";
          sso = false;
          extraConfig = ''
            ${lib.concatMapStrings (range: "allow ${range};\n") tailnetRanges}
            deny all;
            if ($arg_commit !~ "^[0-9a-f]{40}$") { return 400; }
          '';
        };
      }
      // lib.optionalAttrs cfg.rworkerPool.enable (
        lib.genAttrs
          (
            [
              "= /api/v1/operator/queue"
              "= /api/v1/operator/workers"
            ]
            ++ lib.optional cfg.githubActionsAgents.enable "= /api/v1/operator/native-worker"
          )
          (_: {
            # Machine clients: the pool autoscaler sends an API key and GitHub
            # workers their join token, and circus-extras checks both. A sign-in
            # redirect would stop the pool from scaling and GitHub workers from
            # retiring.
            sso = false;
            proxyPass = "http://127.0.0.1:${toString config.services.circus-extras.autoscaler.port}";
            extraConfig = ''
              ${lib.concatMapStrings (range: "allow ${range};\n") tailnetRanges}
              deny all;
            '';
          })
      );
    };
  };

  # The queue-runner's RPC serves the tailnet vhost's certificate: restart it
  # on renewal, since Circus loads the certificate once at start.
  security.acme.certs.${tailnetHost}.reloadServices = [ "circus-queue-runner.service" ];
}
