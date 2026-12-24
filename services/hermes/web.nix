# The gateway Webapp behind nginx, its Kanidm sign-in and its Monit check.
{ config, ... }:
let
  hermesHost = "hermes.${config.domains.main}";
  aiHost = "ai.${config.domains.main}";
  dashboardPort = 9119;
  webappProxy = {
    proxyPass = "http://127.0.0.1:${toString dashboardPort}";
    proxyWebsockets = true;
    # The module appends its recommended headers after extraConfig; keep the
    # explicit set below as the single source.
    recommendedProxySettings = false;
    extraConfig = ''
      proxy_set_header X-Real-IP $remote_addr;
      proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      proxy_set_header X-Forwarded-Proto $scheme;
      proxy_set_header X-Forwarded-Host $host;
      proxy_set_header X-Forwarded-Server $hostname;
      # With a declared public URL Hermes accepts its public Host and Origin
      # (and sets cookies for them): pass them through unchanged.
      proxy_set_header Host $host;
      proxy_set_header Origin $http_origin;
    '';
  };
in
{
  services = {
    hermes-agent.settings = {
      # The gateway Webapp handles Kanidm sign-in using its public URL.
      # nginx proxies to the loopback listener.
      webapp = {
        enabled = true;
        host = "127.0.0.1";
        port = dashboardPort;
        public_url = "https://${hermesHost}";
      };
    };

    nginx.virtualHosts = {
      ${hermesHost} = {
        enableACME = false;
        useACMEHost = "wildcard.${config.domains.main}";
        forceSSL = true;
        locations."/" = webappProxy;
      };

      # Keep ai.brkn.lol as a convenient alias without maintaining a second
      # dashboard endpoint.
      ${aiHost} = {
        enableACME = false;
        useACMEHost = "wildcard.${config.domains.main}";
        forceSSL = true;
        locations."/".return = "308 https://${hermesHost}$request_uri";
      };
    };

    monit.checks = {
      hermes = {
        type = "host";
        address = "127.0.0.1";
        group = "container-services";
        restartUnit = "hermes-agent.service";
        conditions = ''
            with timeout 180 seconds
          if failed
            port ${toString dashboardPort}
            protocol http
            request "/api/status"
            with timeout 90 seconds
          then restart
          if 5 restarts within 10 cycles then alert
        '';
      };
    };
  };

  # The browser UI is the gateway Webapp (settings.webapp above), served by
  # hermes-agent.service itself; the standalone dashboard is deprecated.
  # Kanidm publishes a separate issuer for each OIDC client.
  systemd.services.hermes-agent.environment = {
    HERMES_DASHBOARD_OIDC_ISSUER = "${config.services.kanidm.server.settings.origin}/oauth2/openid/hermes";
    HERMES_DASHBOARD_OIDC_CLIENT_ID = "hermes";
  };
}
