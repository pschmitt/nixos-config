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
    authelia = false;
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
    ''
    + lib.optionalString tailnetOnly ''
      ${lib.concatMapStrings (range: "allow ${range};\n") tailnetRanges}
      deny all;
    ''
    + ''
      limit_except ${methods} { deny all; }
    '';
  };

in
{
  services.nginx.virtualHosts = {
    ${publicHost} = {
      enableACME = true;
      forceSSL = true;
      authelia = {
        enable = true;
        # The authz endpoint is on another host: resolve it at runtime.
        resolver.addresses =
          if config.networking.nameservers != [ ] then config.networking.nameservers else [ "127.0.0.53" ];
      };
      locations = {
        "= /favicon.ico" = faviconLocation;
        # The flow cookie is scoped to the host that starts OIDC. Start
        # on the callback host even when following a public dashboard link.
        "= /api/v1/auth/oidc/authelia" = lib.mkIf ((cfg.settings.oauth.oidc or { }) ? authelia) {
          return = "302 https://${buildHost}/api/v1/auth/oidc/authelia$is_args$args";
          authelia = false;
        };
        "/" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          proxyWebsockets = true;
        };
      }
      // lib.optionalAttrs ((cfg.settings.oauth.oidc or { }) ? authelia-main) {
        "= /login" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          extraConfig = ''
            set $circus_login_mode "$request_method:$arg_error:$arg_local";
            if ($circus_login_mode = "GET::") {
              return 302 /api/v1/auth/oidc/authelia-main$is_args$args;
            }
          '';
        };
        "= /api/v1/auth/oidc/authelia-main" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          authelia = false;
        };
        "= /api/v1/auth/oidc/authelia-main/callback" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          authelia = false;
          extraConfig = "access_log off;\n";
        };
      }
      // lib.optionalAttrs cfg.githubWebhook.enable {
        # GitHub cannot log in; Circus checks the HMAC signature.
        "/api/v1/webhooks/" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          authelia = false;
        };
        "= /api/v1/webhooks/github" = {
          proxyPass = "http://127.0.0.1:${toString config.services.circus-extras.githubWebhook.port}";
          authelia = false;
        };
      };
    };

    ${buildHost} =
      let
        oidc = (config.services.circus.settings.oauth.oidc or { }) ? authelia;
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
        authelia = {
          enable = true;
          resolver.addresses =
            if config.networking.nameservers != [ ] then config.networking.nameservers else [ "127.0.0.53" ];
        };
        locations =
          lib.mapAttrs (_: location: location // lib.optionalAttrs oidc { authelia = false; }) (
            dashboardRoutes
            // {
              "= /favicon.ico" = faviconLocation;
            }
            // lib.optionalAttrs oidc {
              "= /api/v1/auth/oidc/authelia" = dashboardLocation false "GET" "";
              "= /api/v1/auth/oidc/authelia/callback" =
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
            # explicit local login and sign-in errors behind Authelia.
            "= /login" = login // {
              authelia = true;
              extraConfig = login.extraConfig + ''
                set $circus_login_mode "$request_method:$arg_error:$arg_local";
                if ($circus_login_mode = "GET::") {
                  return 302 /api/v1/auth/oidc/authelia$is_args$args;
                }
              '';
            };
          };
      };

    # Binary cache for agents: tailnet clients only, no SSO (Nix cannot
    # log in). The server only serves paths Circus built or evaluated.
    ${tailnetHost} = {
      # Also in the certificate, which the queue-runner's RPC serves.
      serverAliases = lib.remove tailnetHost (config.domains.meshHosts "circus");
      enableACME = true;
      forceSSL = true;
      authelia = {
        enable = true;
        resolver.addresses =
          if config.networking.nameservers != [ ] then config.networking.nameservers else [ "127.0.0.53" ];
      };
      locations = {
        "/".return = "404";
        "= /dash".return = "302 https://${buildHost}/";
        "= /simple".return = "302 https://${buildHost}/";
        "= /builds".return = "302 https://${publicHost}/builds";
        "~ \"^/(dash|simple)/project/[0-9a-f-]{36}$\"".return = "302 https://${buildHost}$request_uri";
        "~ \"^/build/[0-9a-f-]{36}/log$\"".return = "302 https://${buildHost}$request_uri";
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
          authelia = false;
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
          authelia = false;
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
            # The autoscaler checks demand and assigned jobs with an API key.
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
