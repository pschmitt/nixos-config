{
  config,
  lib,
  outputs,
  pkgs,
  ...
}:
let
  host = "sso.${config.domains.main}";
  origin = "https://${host}";
  secret = name: config.sops.secrets."kanidm/${name}".path;
  kanidmHost = config.services.kanidm.server.settings.domain;
  backendPort = config.services.lb-backend.port;

  # Virtual hosts on every server that sign in through this proxy: this
  # host's own, plus the other servers' (read lazily from their
  # configurations; only names and sso settings are evaluated). A mesh-only
  # vhost is named after its first mesh domain (Tailscale); show its .vpn
  # name instead, and leave out mesh copies of an app that already has a
  # public name.
  inherit (config.domains) vpn;
  isMesh = domain: lib.any (mesh: lib.hasSuffix ".${mesh}" domain) config.domains.mesh;
  otherServers = lib.filterAttrs (
    name: system:
    name != config.networking.hostName && (system.config.hardware.type or null) == "server"
  ) outputs.nixosConfigurations;
  fleetVhosts = lib.concatMap (cfg: lib.attrsToList cfg.services.nginx.virtualHosts) (
    [ config ] ++ map (system: system.config) (lib.attrValues otherServers)
  );
  gatedVhosts = lib.filter (
    { value, ... }: value.sso.enable && value.sso.provider == "kanidm"
  ) fleetVhosts;
  appOf =
    vhostName: vhost:
    let
      primary = if vhost.serverName != null then vhost.serverName else vhostName;
      domain = lib.findFirst (lib.hasSuffix ".${vpn}") primary ([ primary ] ++ vhost.serverAliases);
      labels = lib.splitString "." domain;
      label = lib.head labels;
      # browser.rofl-13.brkn.lol -> "Browser (rofl-13)"
      site = lib.elemAt labels 1;
    in
    {
      inherit domain label;
      mesh = isMesh domain;
      named = vhost.sso.displayName != null;
      name =
        (if vhost.sso.displayName != null then vhost.sso.displayName else lib.toSentenceCase label)
        + lib.optionalString (outputs.nixosConfigurations ? ${site}) " (${site})";
    };
  # Several hosts can serve the same domain (HA pairs, a circus vhost on
  # each circus host): keep one entry per domain, preferring a named one.
  allApps = lib.mapAttrsToList (_: apps: lib.findFirst (app: app.named) (lib.head apps) apps) (
    lib.groupBy (app: app.domain) (map ({ name, value }: appOf name value) gatedVhosts)
  );
  publicLabels = map (app: app.label) (lib.filter (app: !app.mesh) allApps);
  protectedApps = lib.sort (a: b: a.name < b.name) (
    lib.filter (app: !(app.mesh && lib.elem app.label publicLabels)) allApps
  );

  portal = pkgs.writeTextDir "index.html" ''
    <!DOCTYPE html>
    <html lang="en">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <title>oauth2-proxy: protected apps</title>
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

  icon = pkgs.fetchurl {
    url = "https://raw.githubusercontent.com/oauth2-proxy/oauth2-proxy/v7.15.6/docs/static/img/logos/OAuth2_Proxy_icon.svg";
    hash = "sha256-7d14/2OgFEcZxC0DKJdvwgmfynv5BTj8wOBhYwpcAWU=";
  };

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
      "= /icon.svg".alias = icon;
      # auth_request takes no query string: add the group in proxy_pass.
      "= /internal/portal-auth" = {
        proxyPass = "${config.services.oauth2-proxy.httpAddress}/oauth2/auth?allowed_groups=admins";
        extraConfig = ''
          internal;
          proxy_pass_request_body off;
          proxy_set_header Content-Length "";
        '';
      };
      # The list names internal services, so it needs a signed-in user. A
      # server without gated sites of its own (the standby) sends people to
      # Kanidm's app list instead.
      "= /".extraConfig =
        if protectedApps == [ ] then
          "return 302 ${config.services.kanidm.server.settings.origin}/ui/apps;"
        else
          ''
            # Like the gated sites it lists, the portal is for admins only;
            # anyone else gets Kanidm's list of the apps they may use.
            auth_request /internal/portal-auth;
            error_page 401 =302 /oauth2/start?rd=${origin}/;
            error_page 403 =302 ${config.services.kanidm.server.settings.origin}/ui/apps;
            # A URI ending in "/" goes through the index module, so serve the
            # file with try_files rather than an alias.
            root ${portal};
            try_files /index.html =404;
          '';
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
