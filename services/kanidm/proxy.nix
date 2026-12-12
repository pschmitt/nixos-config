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

  # Virtual hosts on this server that sign in through this proxy.
  protectedApps = lib.sort (a: b: a.name < b.name) (
    lib.mapAttrsToList
      (
        vhostName: vhost:
        let
          domain = if vhost.serverName != null then vhost.serverName else vhostName;
        in
        {
          inherit domain;
          name = lib.toSentenceCase (lib.head (lib.splitString "." domain));
        }
      )
      (
        lib.filterAttrs (
          _: vhost: vhost.authelia.enable && vhost.authelia.provider == "kanidm"
        ) config.services.nginx.virtualHosts
      )
  );

  portal = pkgs.writeText "protected-apps.html" ''
    <!DOCTYPE html>
    <html lang="en">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <title>Protected apps</title>
      <link rel="icon" href="/icon.svg">
      <style>
        :root { color-scheme: dark; }
        body { margin: 0; font: 16px/1.5 system-ui, sans-serif; background: #212529; color: #dee2e6; }
        main { max-width: 56rem; margin: 0 auto; padding: 2rem 1.5rem; }
        h1 { font-weight: 400; margin: 0 0 1.5rem; padding-bottom: .5rem; border-bottom: 1px solid #495057; }
        ul { list-style: none; margin: 0; padding: 0; display: grid; gap: 1rem;
             grid-template-columns: repeat(auto-fill, minmax(14rem, 1fr)); }
        a { display: block; padding: 1.25rem; border: 1px solid #495057; border-radius: .375rem;
            color: inherit; text-decoration: none; }
        a:hover, a:focus-visible { border-color: #8ea6ff; background: #2b3035; }
        .name { display: block; font-size: 1.125rem; }
        .domain { display: block; color: #adb5bd; font-size: .875rem; }
        footer { margin-top: 2rem; font-size: .875rem; }
        footer a { display: inline; padding: 0; border: 0; color: #8ea6ff; }
      </style>
    </head>
    <body>
      <main>
        <h1>Protected apps</h1>
        <ul>
    ${
      lib.concatMapStrings (app: ''
        <li><a href="https://${app.domain}/"><span class="name">${app.name}</span><span class="domain">${app.domain}</span></a></li>
      '') protectedApps
    }    </ul>
        <footer><a href="${config.services.kanidm.server.settings.origin}/ui/apps">All applications</a></footer>
      </main>
    </body>
    </html>
  '';

  icon = pkgs.writeText "protected-apps.svg" ''
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128">
      <rect width="128" height="128" rx="28" fill="#3b4ba8"/>
      <g fill="#ffffff">
        <rect x="28" y="28" width="30" height="30" rx="7"/>
        <rect x="70" y="28" width="30" height="30" rx="7"/>
        <rect x="28" y="70" width="30" height="30" rx="7"/>
      </g>
      <path d="M85 68l15 6v10c0 9-6.5 15.5-15 18-8.5-2.5-15-9-15-18V74z" fill="#ffd166"/>
    </svg>
  '';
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
    # Owner-only sites behind the gate (authelia.kanidmGroup).
    kanidm.provision.groups.sso-admins.members = [ config.mainUser.username ];
    kanidm.provision.systems.oauth2.nginx-proxy = {
      displayName = "Protected apps";
      imageFile = icon;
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

    # Authelia's old address: old bookmarks and links land on Kanidm.
    nginx.virtualHosts."auth.${config.domains.main}" = {
      enableACME = true;
      forceSSL = true;
      locations."/".return = "301 ${config.services.kanidm.server.settings.origin}/";
    };

    nginx.virtualHosts.${host} = {
      useACMEHost = "wildcard.${config.domains.main}";
      forceSSL = true;
      extraConfig = "access_log off;";
      locations = {
        "/oauth2/".proxyPass = config.services.oauth2-proxy.httpAddress;
        # The list names internal services, so it needs a signed-in user.
        "= /".extraConfig = ''
          auth_request /oauth2/auth;
          error_page 401 =302 /oauth2/start?rd=${origin}/;
          default_type text/html;
          alias ${portal};
        '';
        "= /icon.svg".alias = icon;
      };
    };
  };
}
