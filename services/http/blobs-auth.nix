# Kanidm sign-in for blobs.<main domain>. nginx only serves files and cannot do
# OIDC itself, so an oauth2-proxy of its own, on /oauth2/ of the same host,
# holds the "blobs" client and its session. It is separate from the shared
# gateway (services/kanidm/proxy.nix).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  host = "blobs.${config.domains.main}";
  address = "127.0.0.1:4181";
  secret = name: config.sops.secrets."blobs/${name}".path;

  proxy = path: extraConfig: {
    proxyPass = "http://${address}${path}";
    inherit extraConfig;
  };
  # A sub-request: no body, and never the Basic Auth credentials.
  subRequest = ''
    internal;
    proxy_pass_request_body off;
    proxy_set_header Content-Length "";
    proxy_set_header Authorization "";
  '';
  # The OIDC tokens make Set-Cookie on the callback exceed nginx's defaults.
  buffers = ''
    proxy_buffer_size 128k;
    proxy_buffers 4 256k;
    proxy_busy_buffers_size 256k;
  '';
  # The vhost also answers on http, but the session cookies need https.
  httpsOnly = ''
    if ($scheme = http) {
      return 302 https://$host$request_uri;
    }
  '';
in
{
  config = lib.mkIf config.services.http-static.enableDefaultSites {
    sops.secrets = lib.genAttrs [ "blobs/oidc-client-secret" "blobs/oidc-cookie-secret" ] (
      _: config.sops.mkHostSecret { restartUnits = [ "oauth2-proxy-blobs.service" ]; }
    );

    systemd.services.oauth2-proxy-blobs = {
      description = "Kanidm sign-in for ${host}";
      wantedBy = [ "multi-user.target" ];
      after = [
        "kanidm.service"
        "network-online.target"
        "nginx.service"
      ];
      wants = [ "network-online.target" ];
      # It exits when Kanidm's discovery document is not reachable yet.
      startLimitIntervalSec = 0;
      serviceConfig = {
        ExecStart = lib.escapeShellArgs [
          (lib.getExe pkgs.oauth2-proxy)
          "--provider=oidc"
          "--oidc-issuer-url=${config.services.kanidm.server.settings.origin}/oauth2/openid/blobs"
          "--client-id=blobs"
          "--client-secret-file=%d/client-secret"
          "--code-challenge-method=S256"
          "--scope=openid profile email"
          "--redirect-url=https://${host}/oauth2/callback"
          "--email-domain=*"
          "--http-address=${address}"
          "--upstream=static://404"
          "--reverse-proxy=true"
          "--trusted-proxy-ip=127.0.0.1"
          "--skip-provider-button=true"
          "--request-logging=false"
          # __Host-: bound to this host name, https only.
          "--cookie-name=__Host-blobs"
          "--cookie-secret-file=%d/cookie-secret"
          "--cookie-samesite=lax"
          # As long as the Kanidm session (sessionSeconds in ../kanidm).
          "--cookie-expire=120h"
        ];
        LoadCredential = [
          "client-secret:${secret "oidc-client-secret"}"
          "cookie-secret:${secret "oidc-cookie-secret"}"
        ];
        Restart = "always";
        RestartSec = 5;
        DynamicUser = true;
        CapabilityBoundingSet = "";
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        PrivateDevices = true;
        ProtectHome = true;
        ProtectKernelTunables = true;
        ProtectControlGroups = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
      };
    };

    services.nginx.virtualHosts.${host}.locations = {
      "/oauth2/" = proxy "" (httpsOnly + buffers);

      # The page asks who is signed in; "nobody" is an empty 204, not an error.
      "= /oauth2/userinfo" = proxy "" ''
        proxy_intercept_errors on;
        error_page 401 = @blobs_anonymous;
      '';
      "@blobs_anonymous".return = "204";

      "= /internal/oauth2/auth" = proxy "/oauth2/auth" subRequest;
      "= /internal/oauth2/start" = proxy "/oauth2/start" (
        subRequest
        + buffers
        + ''
          proxy_method GET;
          proxy_set_header X-Auth-Request-Redirect $request_uri;
        ''
      );

      "/private/".extraConfig = ''
        # Browsers sign in through Kanidm; download clients that cannot
        # complete an interactive login use Basic Auth instead.
        satisfy any;
        auth_basic "Private blob downloads";
        auth_basic_user_file ${config.sops.secrets."http-static/blobs-htpasswd".path};
        auth_request /internal/oauth2/auth;
        # Ask again every time, or the browser's copy outlives the sign-out.
        add_header Cache-Control "private, no-cache";

        set $blobs_basic_request 0;
        if ($http_authorization != "") {
          set $blobs_basic_request 1;
        }
        error_page 401 = @blobs401;
      '';
      "@blobs401".extraConfig = ''
        if ($blobs_basic_request = 1) {
          return 401;
        }
        ${httpsOnly}
        rewrite ^ /internal/oauth2/start? last;
      '';
    };
  };
}
