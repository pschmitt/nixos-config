{ config, ... }:
let
  host = "sso.${config.domains.main}";
  origin = "https://${host}";
  secret = name: config.sops.secrets."kanidm/${name}".path;
in
{
  sops.secrets = {
    "kanidm/proxy-client-secret" = config.sops.mkHostSecret { };
    "kanidm/proxy-cookie-secret" = config.sops.mkHostSecret { };
  };

  sops.templates."kanidm/nginx-proxy-secret" = {
    content = config.sops.placeholder."kanidm/proxy-client-secret";
    owner = "kanidm";
    group = "kanidm";
    mode = "0400";
    restartUnits = [ "kanidm.service" ];
  };

  systemd.services.oauth2-proxy = {
    after = [ "kanidm.service" ];
    wants = [ "kanidm.service" ];
  };

  services = {
    kanidm.provision.systems.oauth2.nginx-proxy = {
      displayName = "Web services";
      originLanding = origin;
      originUrl = "${origin}/oauth2/callback";
      basicSecretFile = config.sops.templates."kanidm/nginx-proxy-secret".path;
      preferShortUsername = true;
      scopeMaps.idm_all_persons = [
        "openid"
        "profile"
        "email"
        "groups_name"
      ];
    };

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
        expire = "12h";
      };
      extraConfig = {
        code-challenge-method = "S256";
        cookie-samesite = "lax";
        skip-provider-button = true;
        whitelist-domain = [ ".${config.domains.main}" ];
      };
    };

    nginx.virtualHosts.${host} = {
      useACMEHost = "wildcard.${config.domains.main}";
      forceSSL = true;
      extraConfig = "access_log off;";
      locations = {
        "/oauth2/".proxyPass = config.services.oauth2-proxy.httpAddress;
        "= /".return = "302 ${config.services.kanidm.server.settings.origin}/ui/apps";
      };
    };
  };
}
