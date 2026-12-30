{
  config,
  lib,
  pkgs,
  ...
}:
let
  # How long a sign-in lasts: 5 days.
  sessionSeconds = 5 * 24 * 60 * 60;
  clients = {
    # adbhub on fnuc: on its mesh names (adb.fnuc.<mesh>) and publicly as
    # adb.<main domain> through the load balancer.
    adbhub =
      let
        hosts = [ "adb.${config.domains.main}" ] ++ map (mesh: "adb.fnuc.${mesh}") config.domains.mesh;
      in
      {
        displayName = "adbhub";
        landing = "https://${builtins.head hosts}";
        callback = "/auth/oidc/callback";
        extraRedirects = map (host: "https://${host}/auth/oidc/callback") (builtins.tail hosts);
        # Same value as adbhub/oidc-client-secret in the fnuc host file.
        secret = "adbhub/oidc-client-secret";
        accessGroup = "adbhub-users";
        pkce = true;
        groupScope = "groups";
        icon = {
          url = "https://raw.githubusercontent.com/pschmitt/adbhub/f9c672ba934c89a11c67e8d686a30e8f24dc1970/assets/logo.svg";
          hash = "sha256-M9Kvna8ew+WvOsqaely3yG76fnhI7Q3Yfe8Sp1BzX9I=";
        };
      };
    # Actual Budget on fnuc, mesh and LAN only (private services/finance-trial.nix).
    actual =
      let
        # the vpn name first: it is the one Actual is told it runs on
        hosts = map (mesh: "actual.fnuc.${mesh}") (
          lib.unique ([ config.domains.vpn ] ++ config.domains.mesh)
        );
      in
      {
        displayName = "Actual Budget";
        landing = "https://${builtins.head hosts}";
        callback = "/openid/callback";
        extraRedirects = map (host: "https://${host}/openid/callback") (builtins.tail hosts);
        # Same value as actual/oidc-client-secret in the fnuc host file.
        secret = "actual/oidc-client-secret";
        accessGroup = "finance-users";
        pkce = true;
        legacyCrypto = true;
        icon = {
          url = "https://raw.githubusercontent.com/actualbudget/actual/v26.12.0/packages/desktop-client/public/apple-touch-icon.png";
          hash = "sha256-vk7EHp/m3a9hMRAFBg8lA4ZU7lQM2mooR3guwK2GMWQ=";
        };
      };
    alles = {
      displayName = "Alles";
      landing = "https://alles.${config.domains.main}";
      callback = "/auth/callback";
      secret = "alles/oidc/clientSecret";
      pkce = true;
      accessGroup = "alles-users";
      groupScope = "groups";
      legacyCrypto = true;
      icon = {
        url = "https://raw.githubusercontent.com/pschmitt/alles/56fe468a4089c8aeb11130982e5d857ca879c003/web/icons/apple-touch-icon.png";
        hash = "sha256-6bomrUI0RyCM8ZsSOBSoy0uQvo4JUow0WffDyGv8L1I=";
      };
    };
    # The private/ folder of the file archive (services/http/blobs-auth.nix).
    blobs = {
      displayName = "Blobs";
      landing = "https://blobs.${config.domains.main}";
      callback = "/oauth2/callback";
      secret = "blobs/oidc-client-secret";
      accessGroup = "blobs-users";
      pkce = true;
      icon = ../http/static/favicon.svg;
    };
    browser-daemon = {
      displayName = "Browser Daemon";
      landing = "https://browser.${config.domains.main}";
      callback = "/auth/oidc/callback";
      # Every name a browser reaches a daemon by: rofl-10's public vhosts
      # (hosts/rofl-10/browserless-public.nix) and each node's mesh names.
      extraRedirects =
        let
          nodes = [
            "fnuc"
            "lrz"
            "rofl-10"
            "rofl-13"
            "rofl-14"
            "rofl-15"
            "rofl-16"
            "rofl-wiit-01"
          ];
        in
        map (domain: "https://${domain}/auth/oidc/callback") (
          map (node: "browser.${node}.${config.domains.main}") nodes
          ++ lib.concatMap (mesh: map (node: "browser.${node}.${mesh}") nodes) config.domains.mesh
        );
      secret = "browser-daemon/oidc-client-secret";
      accessGroup = "browser-daemon-users";
      pkce = true;
      groupScope = "groups_name";
      icon = {
        url = "https://raw.githubusercontent.com/pschmitt/browser-daemon/957f04b/assets/icons/icon-192.png";
        hash = "sha256-9KzfVi6UnagEyrB/dqgKoOvn8iqbbzc13/zpynEL6I8=";
      };
    };
    circus-dashboard = {
      displayName = "Circus";
      landing = "https://circus.${config.domains.main}";
      callback = "/api/v1/auth/oidc/kanidm-main/callback";
      # The build.* dashboard is a second Circus provider entry.
      extraRedirects = [ "https://build.${config.domains.main}/api/v1/auth/oidc/kanidm/callback" ];
      secret = "circus/oidc-client-secret";
      pkce = true;
      groupScope = "groups_name";
      accessGroup = "circus-admin";
      icon = {
        url = "https://raw.githubusercontent.com/pschmitt/circus/e9e2d3213a6cd199c91b1e728c5496df03773afe/crates/server/static/favicon.svg";
        hash = "sha256-3cKpoLpsOiG8BP1ccKLvwXH0i7CIE6MKH1/xhd47sM0=";
      };
    };
    dawarich = {
      displayName = "Dawarich";
      landing = "https://dawarich.${config.domains.main}";
      accessGroup = "dawarich-users";
      callback = "/users/auth/openid_connect/callback";
      secret = "compose/dawarich/oidc-client-secret";
      pkce = false;
      icon = {
        url = "https://raw.githubusercontent.com/Freika/dawarich/32ee5dbf06ceb401ad49b1b0854f6cf0d7e56165/app/assets/images/favicon/apple-touch-icon.png";
        hash = "sha256-cFrrjmmZ6ayy3/MrlL9k/HHWHH3xiIOya5rWkwIH26E=";
      };
    };
    endurain = {
      displayName = "Endurain";
      landing = "https://endurain.${config.domains.main}";
      callback = "/api/v1/public/idp/callback/kanidm";
      secret = "kanidm/endurain-client-secret";
      pkce = true;
      icon = {
        url = "https://raw.githubusercontent.com/endurain-project/endurain/v0.22.1/frontend/public/apple-touch-icon.png";
        hash = "sha256-tNxm18ORWju8eGA3+kuqwp+mX1AkVmDzr1ySleIdCbM=";
      };
    };
    forgejo = {
      displayName = "Forgejo";
      landing = "https://git.${config.domains.main}";
      callback = "/user/oauth2/kanidm/callback";
      secret = "forgejo/oidc-client-secret";
      pkce = false;
      legacyCrypto = true;
      icon = {
        url = "https://codeberg.org/forgejo/forgejo/raw/tag/v15.0.12/public/assets/img/logo.svg";
        hash = "sha256-mXvqG5TJtApPWdRbEnEZpRs2Ttt9nWiQRdSpeHZznok=";
      };
    };
    # Fuffies on fnuc, mesh and LAN only (private services/fuffies.nix).
    fuffies =
      let
        hosts = map (mesh: "fuffies.fnuc.${mesh}") (
          lib.unique ([ config.domains.vpn ] ++ config.domains.mesh)
        );
      in
      {
        displayName = "Fuffies";
        landing = "https://${builtins.head hosts}";
        callback = "/auth/callback";
        extraRedirects = map (host: "https://${host}/auth/callback") (builtins.tail hosts);
        # Same value as fuffies/oidc-client-secret in the fnuc host file.
        secret = "fuffies/oidc-client-secret";
        accessGroup = "fuffies-users";
        pkce = true;
        icon = {
          url = "https://raw.githubusercontent.com/pschmitt/fuffies/2fa510271bf1bbd5bcf1a48f839f06e8367cd1f9/web/icons/logo-512.png";
          hash = "sha256-ZrvQJFDzz26C+MxBrKpkUHSbTLsKLYHvGuTQgTaRYlo=";
        };
      };
    immich = {
      displayName = "Immich";
      landing = "https://img.${config.domains.main}";
      callback = "/auth/login";
      extraRedirects = [
        "https://img.${config.domains.main}/user-settings"
        "app.immich:///oauth-callback"
      ]
      ++
        lib.concatMap
          (host: [
            "https://${host}.${config.domains.main}/auth/login"
            "https://${host}.${config.domains.main}/user-settings"
          ])
          [
            "immich"
            "img.${config.networking.hostName}"
            "immich.${config.networking.hostName}"
          ];
      secret = "immich/oidc-client-secret";
      accessGroup = "media";
      pkce = false;
      legacyCrypto = true;
      icon = {
        url = "https://raw.githubusercontent.com/immich-app/immich/v3.4.2/docs/static/img/favicon.png";
        hash = "sha256-dxJ2MbymRMTQ8z9yZViGsmIUg6D/DwYyt7+X1fnj4og=";
      };
    };
    karakeep = {
      displayName = "Karakeep";
      landing = "https://karakeep.${config.domains.main}";
      callback = "/api/auth/callback/custom";
      secret = "karakeep/oidc-client-secret";
      accessGroup = "karakeep-users";
      pkce = true;
      icon = {
        url = "https://raw.githubusercontent.com/karakeep-app/karakeep/481c712edf9dbffc1bdbc2cd43922f1893a62d7e/apps/web/public/icons/logo-192.png";
        hash = "sha256-2+GVU5gpci/2dVxd3bqFPbzETmP4vZAGzUh/hkDqN6c=";
      };
    };
    linkding = {
      displayName = "Linkding";
      landing = "https://linkding.${config.domains.main}";
      callback = "/oidc/callback/";
      extraRedirects = [ "https://ld.${config.domains.main}/oidc/callback/" ];
      secret = "linkding/oidc-client-secret";
      pkce = true;
      legacyCrypto = true;
      icon = {
        url = "https://raw.githubusercontent.com/sissbruecker/linkding/24b5ad6cc9bde497b5d1b1e86aed5a2fb7d25c2f/bookmarks/static/logo-192.png";
        hash = "sha256-pKFibhco6q60BYYVOnS+4nEQ7g5y5v98nXuCmbhkVHU=";
      };
    };
    linkwarden = {
      displayName = "Linkwarden";
      landing = "https://linkwarden.${config.domains.main}";
      callback = "/api/v1/auth/callback/oidc";
      secret = "linkwarden/oidc-client-secret";
      accessGroup = "linkwarden-users";
      pkce = true;
      # next-auth only accepts RS256 ID tokens by default.
      legacyCrypto = true;
      icon = {
        url = "https://raw.githubusercontent.com/linkwarden/linkwarden/789aa2b0ad585341867b38a26d4c5e80973aa572/apps/web/public/android-chrome-192x192.png";
        hash = "sha256-Wt9qJkc8/dVURLPIxPwH2MOaymPXBf/2eYMW+A1XBdA=";
      };
    };
    # Peek: Supabase Auth registers Kanidm as custom:kanidm (services/peek.nix).
    peek = {
      displayName = "Peek";
      landing = "https://peek.${config.domains.main}";
      callback = "/auth/v1/callback";
      accessGroup = "peek-users";
      secret = "peek/oidc-client-secret";
      pkce = true;
      icon = {
        url = "https://raw.githubusercontent.com/plhery/peek-delivery-tracker/bc434557639cc5ea8b024fa37ab0e7f85074e9ad/public/icons/icon-192.png";
        hash = "sha256-NPEJspcixFeK2EdIy+p3wrXr0My/6pDKCuKe3NW3XrI=";
      };
    };
    pinchflat = {
      displayName = "Pinchflat";
      landing = "https://pinchflat.${config.domains.main}";
      callback = "/auth/oidc/callback";
      secret = "pinchflat/oidc-client-secret";
      accessGroup = "pinchflat-users";
      pkce = true;
      legacyCrypto = true;
      icon = {
        url = "https://raw.githubusercontent.com/TheBadFella/Pinchflat-NGX/2026.12.1/docs/assets/brand/icon.svg";
        hash = "sha256-jKN4CVXn8XQsiHlhTdf1vmmZdcUFRsjTsFEKSVCwNrw=";
      };
    };
    print-scan-web =
      let
        hosts =
          map (name: "${name}.${config.domains.main}") [
            "print"
            "scan"
            "office"
          ]
          ++ map (mesh: "print.fnuc.${mesh}") config.domains.mesh;
      in
      {
        displayName = "Drucken & Scannen";
        landing = "https://${builtins.head hosts}";
        callback = "/auth/oidc/callback";
        extraRedirects = map (host: "https://${host}/auth/oidc/callback") (builtins.tail hosts);
        public = true;
        pkce = true;
        groupScope = "groups_name";
        accessGroup = "office-users";
        icon = ../../pkgs/local/print-scan-web/icon.svg;
      };
    # postamt on fnuc (hosts/fnuc/postamt.nix): publicly through the load
    # balancer and on fnuc's mesh names. At home it needs no sign-in.
    postamt =
      let
        hosts = [
          "postamt.${config.domains.main}"
        ]
        ++ map (mesh: "postamt.fnuc.${mesh}") config.domains.mesh;
      in
      {
        displayName = "Postamt";
        landing = "https://${builtins.head hosts}";
        callback = "/auth/oidc/callback";
        extraRedirects = map (host: "https://${host}/auth/oidc/callback") (builtins.tail hosts);
        public = true;
        pkce = true;
        groupScope = "groups_name";
        accessGroup = "postamt-users";
        icon = {
          url = "https://raw.githubusercontent.com/pschmitt/postamt/b4cdc0d19a221bf512e3780f96f8ba7b1e9b22ad/web/icons/icon-192.png";
          hash = "sha256-T8fKiNHKC9FECEahUXPeZqU1IJ8ccC5gtGPL19Aq1A8=";
        };
      };
    paperless = {
      displayName = "Paperless-ngx";
      landing = "https://paperless.${config.domains.main}";
      callback = "/accounts/oidc/kanidm/login/callback/";
      # Paperless (allauth) builds the callback from the request host.
      extraRedirects = [
        "https://paperless.rofl-10.${config.domains.main}/accounts/oidc/kanidm/login/callback/"
      ];
      secret = "paperless-ngx/oidc-client-secret";
      pkce = false;
      icon = {
        url = "https://raw.githubusercontent.com/paperless-ngx/paperless-ngx/8afd3d5a56d6e254d46444c28c9fb8ed3e0def40/docs/assets/favicon.png";
        hash = "sha256-l5qXk0Ive85ATT5Du8V33aCxGXbgifZIkWiG99HHiY4=";
      };
    };
    # Grimmory (rofl-11): a public client, its frontend does the PKCE flow.
    # The OIDC settings live in Grimmory's database (admin UI).
    grimmory = {
      displayName = "Grimmory";
      landing = "https://grimmory.${config.domains.main}";
      accessGroup = "grimmory-users";
      callback = "/oauth2-callback";
      # GrimReader (Android). Grimmory must allow it too: oidc_redirect_uris.
      extraRedirects = [ "is.schmitzkr.grimreader://oidc-callback" ];
      public = true;
      pkce = true;
      icon = {
        url = "https://raw.githubusercontent.com/grimmory-tools/grimmory/v3.5.1/frontend/public/icons/icon-192x192.png";
        hash = "sha256-SUaP1Lzdv6HjTl72CGs3N4WbJkALUvXQRzx51QU8UuU=";
      };
    };
    hermes = {
      displayName = "Hermes";
      landing = "https://hermes.${config.domains.main}";
      callback = "/auth/callback";
      public = true;
      pkce = true;
      accessGroup = "hermes-access";
      # Hermes keeps receiving the full SPN (user@id.brkn.lol) as username.
      spnUsername = true;
      icon = {
        url = "https://raw.githubusercontent.com/NousResearch/hermes-agent/0e8f424dc84a3403e8fff81c1d7e8a52c2fdc204/apps/docs/public/img/apple-touch-icon.png";
        hash = "sha256-/cmlS0BE4xsJXXQlN5fXonIDRaqCjILwHgwcrjcZ1D4=";
      };
    };
    # Home Assistant (custom integration auth_oidc). It builds the callback from
    # the request host, so every public name is listed. Password login stays on.
    home-assistant =
      let
        hosts = map (name: "${name}.${config.domains.main}") [
          "ha"
          "hass"
          "homeassistant"
          "home-assistant"
        ];
      in
      {
        displayName = "Home Assistant";
        landing = "https://${builtins.head hosts}";
        callback = "/auth/oidc/callback";
        extraRedirects = map (host: "https://${host}/auth/oidc/callback") (builtins.tail hosts);
        public = true;
        pkce = true;
        accessGroup = "home-assistant-users";
        icon = {
          url = "https://raw.githubusercontent.com/home-assistant/frontend/5aaf0cd579a7faf49d7ce169d809157e0e7f473a/public/static/icons/favicon-192x192.png";
          hash = "sha256-VD98nYI+OJlyOgpKq0cqsY5kQ2oroVDpgL5plceuTRI=";
        };
      };
    jellyfin = {
      displayName = "Jellyfin";
      landing = "https://tv.${config.domains.main}";
      accessGroup = "media";
      # SSO Authentication plugin (K0lin's fork for Jellyfin 12), provider
      # "kanidm"; its config lives in Jellyfin's own (UI-managed) settings.
      callback = "/sso/OID/redirect/kanidm";
      # Jellyfin answers on several names and redirects to the one used.
      extraRedirects = map (host: "https://${host}.${config.domains.main}/sso/OID/redirect/kanidm") [
        "jelly"
        "jellyfin"
        "media"
      ];
      secret = "kanidm/jellyfin-client-secret";
      pkce = true;
      groupScope = "groups_name";
      icon = {
        url = "https://raw.githubusercontent.com/jellyfin/jellyfin-ux/69a2b7b1237732a134dd501ff55b9404cf2d1601/branding/SVG/icon-transparent.svg";
        hash = "sha256-gXwltHRCsZIlBEj+SM1fJl/pGDvHWqEgMLvjNUlSVdE=";
      };
    };
    mealie = {
      displayName = "Mealie";
      landing = "https://nom.${config.domains.main}";
      callback = "/login";
      secret = "mealie/oidc-client-secret";
      pkce = true;
      accessGroup = "mealie-users";
      groupScope = "groups_name";
      icon = {
        url = "https://raw.githubusercontent.com/mealie-recipes/mealie/v3.32.0/frontend/public/icons/android-chrome-512x512.png";
        hash = "sha256-/vhOedacjk6w+Z1GpNTrslK34/Om3QzMNf4b5HldYMs=";
      };
    };
    monarch = {
      displayName = "Monarch";
      landing = "https://monarch.${config.domains.main}";
      callback = "/api/auth/oidc/callback";
      # Same value as monarch/oidc/client-secret in the oci-03 host file.
      secret = "kanidm/monarch-client-secret";
      pkce = true;
      groupScope = "groups_name";
      accessGroup = "monarch-admin";
      icon = {
        url = "https://raw.githubusercontent.com/pschmitt/monarch/b09108c3575f4b4277ff0a8417bc22d4164ad40f/web/public/apple-touch-icon.png";
        hash = "sha256-yUvTPaHoVZPVFHZAZHCOKwZuIlmEL2Fs30hOFOHkNuw=";
      };
    };
    netbox = {
      displayName = "NetBox";
      landing = "https://netbox.${config.domains.main}";
      accessGroup = "netbox-users";
      callback = "/oauth/complete/oidc/";
      secret = "netbox/oidc-client-secret";
      # NetBox's social-core sends no PKCE challenge.
      pkce = false;
      # social-core only accepts RS256 ID tokens (Kanidm defaults to ES256).
      legacyCrypto = true;
      groupScope = "groups_name";
      icon = {
        url = "https://raw.githubusercontent.com/netbox-community/netbox/v4.4.0/netbox/project-static/img/netbox_icon.svg";
        hash = "sha256-qA5x7KgxW+EtHwBe1ohH98eu2Lm/cdq/hHnNQLlquuY=";
      };
    };
    nextcloud = {
      displayName = "Nextcloud";
      landing = "https://c.${config.domains.main}";
      accessGroup = "nextcloud-users";
      callback = "/apps/user_oidc/code";
      # user_oidc builds the callback from the request host. The
      # *.rofl-10 aliases have no certificate, so they cannot sign in anyway.
      extraRedirects = [ "https://nextcloud.${config.domains.main}/apps/user_oidc/code" ];
      secret = "nextcloud/oidc-client-secret";
      pkce = true;
      groupScope = "groups_name";
      icon = {
        url = "https://raw.githubusercontent.com/nextcloud/server/v35.0.3/core/img/favicon-touch.png";
        hash = "sha256-iO4OxeaxypcXcuCQQpcljjHb+qXdPVQK7vwgCas3t/0=";
      };
    };
    # oauth2-proxy, the nginx SSO gate (proxy.nix); its landing page redirects
    # to Kanidm's /ui/apps.
    nginx-proxy = {
      displayName = "oauth2-proxy";
      landing = "https://sso.${config.domains.main}";
      # Every person may sign in; each gated site checks its own group
      # (sso.kanidmGroup).
      accessGroup = "idm_all_persons";
      callback = "/oauth2/callback";
      secret = "kanidm/proxy-client-secret";
      pkce = true;
      groupScope = "groups_name";
      icon = {
        url = "https://raw.githubusercontent.com/oauth2-proxy/oauth2-proxy/v7.15.6/docs/static/img/logos/OAuth2_Proxy_icon.svg";
        hash = "sha256-7d14/2OgFEcZxC0DKJdvwgmfynv5BTj8wOBhYwpcAWU=";
      };
    };
    # The maoline dashboard on fnuc (hosts/fnuc/maoline.nix).
    maoline = {
      displayName = "maoline";
      landing = "https://mao.${config.domains.main}";
      callback = "/auth/callback";
      secret = "maoline/oidc-client-secret";
      accessGroup = "maoline-users";
      pkce = true;
      groupScope = "groups_name";
      icon = {
        url = "https://raw.githubusercontent.com/pschmitt/maoline/680d4db/.github/logo.svg";
        hash = "sha256-jN6fu2u4xUKEJFRySHa8qdB0gMe7Re7NmNab4fpP3ZY=";
      };
    };
    rworker = {
      displayName = "rworker";
      landing = "https://rworker.${config.domains.main}";
      callback = "/auth/callback";
      secret = "rworker/oidc-client-secret";
      accessGroup = "rworker-users";
      pkce = true;
      groupScope = "groups_name";
      icon = {
        url = "https://raw.githubusercontent.com/pschmitt/rworker/75ce59c/assets/rworker-icon.svg";
        hash = "sha256-N7zcV2QL8IdmWp5uy434Gy3ge1b5LvmWSTOM+dw+R8I=";
      };
    };
    silo = {
      displayName = "Silo";
      landing = "https://silo.${config.domains.main}";
      # Provider 6 in Silo's own (UI-managed) OAuth settings.
      callback = "/api/v2/auth/oauth/6/callback";
      secret = "kanidm/silo-client-secret";
      pkce = true;
      groupScope = "groups_name";
      icon = {
        url = "https://raw.githubusercontent.com/Silo-Server/silo-server/411711cd6a4563345fbfc4fec3bbd5622b6d6a4a/web/public/web-app-icon-512.png";
        hash = "sha256-3s6JZZXkrxCHs9GRP4uEU6qPjwKlbUdfp2RiiE6VyTU=";
      };
    };
    stricknani = {
      displayName = "Stricknani";
      landing = "https://wolle.anika.blue";
      accessGroup = "stricknani-users";
      callback = "/api/v2/auth/oidc/callback/kanidm";
      secret = "stricknani/oidc/clientSecret";
      pkce = true;
      icon = {
        url = "https://raw.githubusercontent.com/pschmitt/stricknani/16b078bb05ec70e6d4ac8d323c209223b14c2fc0/web/static/icons/icon-512.png";
        hash = "sha256-ffKAeJy8dX1FdiEGdCwlXcFTWqFqT9UqClNzFeNVWiQ=";
      };
    };
    tdarr = {
      displayName = "Tdarr";
      landing = "https://tdarr.${config.domains.main}";
      callback = "/api/v2/public/auth/sso/oidc/callback";
      extraRedirects = [
        "https://tdarr.rofl-11.${config.domains.main}/api/v2/public/auth/sso/oidc/callback"
      ];
      secret = "tdarr/oidc-client-secret";
      accessGroup = "tdarr-users";
      pkce = true;
      icon = {
        url = "https://raw.githubusercontent.com/homarr-labs/dashboard-icons/a3b1928ca23eb004d33577c7473474aeb0d58bef/svg/tdarr.svg";
        hash = "sha256-+d6+TspItg6Q4GrGHM7hBUdCJh1i3JFFASs3Yh3c5Gk=";
      };
    };
    # The tmux-harness web UI on fnuc (services/tmux-harness-web.nix),
    # publicly through the load balancer.
    tmux-harness = {
      displayName = "tmux";
      landing = "https://tmux.${config.domains.main}";
      callback = "/auth/callback";
      public = true;
      pkce = true;
      groupScope = "groups_name";
      accessGroup = "tmux-harness-users";
      icon = {
        url = "https://raw.githubusercontent.com/pschmitt/tmux-harness/053f2f63dc3ac337703057d8f31cbe98b6601e66/assets/logo.svg";
        hash = "sha256-z2zC1jCoYUS8lt7DxSbzSaJQYSKzHqdlsADuCCJIORM=";
      };
    };
    trek = {
      displayName = "TREK";
      landing = "https://trek.${config.domains.main}";
      accessGroup = "trek-users";
      callback = "/api/auth/oidc/callback";
      secret = "trek/oidc-client-secret";
      pkce = true;
      groupScope = "groups_name";
      icon = {
        url = "https://raw.githubusercontent.com/mauriceboe/trek/b97d3b49042e5c031209817565166ecee6ff2e6d/client/public/icons/icon.svg";
        hash = "sha256-DWXxUmn4RNFgi9sx4BYhG29cQs6ndd+ZVhG0P83CxxQ=";
      };
    };
    wallos = {
      displayName = "Wallos";
      landing = "https://subs.${config.domains.main}";
      callback = "/index.php";
      secret = "wallos/oidc-client-secret";
      pkce = false;
      icon = {
        url = "https://raw.githubusercontent.com/ellite/Wallos/8119df430006d8e62f87a06dd3380578135803a2/images/icon/apple-touch-icon.png";
        hash = "sha256-EZZf3+XED1/ku7CwRw9EGFFpp8coS0HRo+Dnx7sY318=";
      };
    };
  };
  secretName = name: "kanidm/oauth2/${name}";
  provisionedPeople = "kanidm/people.json";
  secondUser = config.sops.placeholder."kanidm/second-user";

  dashboardIconsRev = "a3b1928ca23eb004d33577c7473474aeb0d58bef";
  dashboardIcon = path: hash: {
    url = "https://raw.githubusercontent.com/homarr-labs/dashboard-icons/${dashboardIconsRev}/${path}";
    inherit hash;
  };

  smokepingIcon = dashboardIcon "png/smokeping.png" "sha256-mNK3wfYV36dmtnBrm8+dBMet2xsnMgIkcsQ5tH3x/GM=";
  syncthingIcon = dashboardIcon "svg/syncthing.svg" "sha256-ZdFDD3UivqBQclmSnwAz18YlOdFHV9fG9bYldOtNotM=";
  vncIcon = dashboardIcon "svg/novnc.svg" "sha256-Wt63OjD2Ns/NS5PtGW5HEjshT5wvd9w82f02ejeYcTU=";

  portalOauth2 = lib.mapAttrs (
    _name: app:
    {
      inherit (app) displayName;
      originLanding = app.landing;
      originUrl = "${lib.removeSuffix "/" app.landing}/oauth2/noop";
      public = false;
      scopeMaps.${app.accessGroup} = [ "openid" ];
    }
    // lib.optionalAttrs (app.icon != null) {
      imageFile = if builtins.isAttrs app.icon then pkgs.fetchurl app.icon else app.icon;
    }
  ) config.services.kanidm.portalApps;
in
{
  imports = [ ./server.nix ];

  options.services.kanidm.portalApps = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          displayName = lib.mkOption {
            type = lib.types.str;
            description = "Application name shown on Kanidm's /ui/apps page.";
          };

          landing = lib.mkOption {
            type = lib.types.str;
            description = "URL opened when clicking the app tile on /ui/apps.";
          };

          accessGroup = lib.mkOption {
            type = lib.types.str;
            default = "admins";
            description = "Kanidm group allowed to see this tile on /ui/apps.";
          };

          icon = lib.mkOption {
            type = lib.types.nullOr (
              lib.types.either lib.types.path (
                lib.types.submodule {
                  options = {
                    url = lib.mkOption {
                      type = lib.types.str;
                    };
                    hash = lib.mkOption {
                      type = lib.types.str;
                    };
                  };
                }
              )
            );
            default = null;
            description = "Optional icon file path or fetchurl attrset for /ui/apps.";
          };
        };
      }
    );
    default = { };
    description = ''
      Bookmark tiles shown on Kanidm's /ui/apps page for applications gated by
      oauth2-proxy (nginx auth_request) rather than native OIDC. Provisioned as
      confidential OAuth2 clients with no exported secret and a no-op redirect
      URI so they cannot be used to mint tokens.
    '';
  };

  config = {

    sops.secrets = {
      "actual/oidc-client-secret" = config.sops.mkHostSecret { };
      "adbhub/oidc-client-secret" = config.sops.mkHostSecret { };
      # Secrets of apps on other hosts: copies of what the app reads (monarch)
      # or the app's own value (silo). Circus' is the shared one.
      "browser-daemon/oidc-client-secret" = { };
      "circus/oidc-client-secret" = { };
      "forgejo/oidc-client-secret" = config.sops.mkHostSecret { };
      "fuffies/oidc-client-secret" = config.sops.mkHostSecret { };
      "immich/oidc-client-secret" = config.sops.mkHostSecret { };
      "kanidm/endurain-client-secret" = config.sops.mkHostSecret { };
      "kanidm/jellyfin-client-secret" = config.sops.mkHostSecret { };
      "kanidm/monarch-client-secret" = config.sops.mkHostSecret { };
      "kanidm/second-user" = config.sops.mkHostSecret { };
      "kanidm/second-user-email" = config.sops.mkHostSecret { };
      "kanidm/silo-client-secret" = config.sops.mkHostSecret { };
      "maoline/oidc-client-secret" = config.sops.mkHostSecret { };
      "pinchflat/oidc-client-secret" = config.sops.mkHostSecret { };
      "rworker/oidc-client-secret" = config.sops.mkHostSecret { };
      "tdarr/oidc-client-secret" = config.sops.mkHostSecret { };
    };
    sops.templates =
      lib.mapAttrs' (
        name: client:
        lib.nameValuePair (secretName name) {
          content = config.sops.placeholder.${client.secret};
          owner = "kanidm";
          group = "kanidm";
          mode = "0400";
          restartUnits = [ "kanidm.service" ];
        }
      ) (lib.filterAttrs (_: client: client ? secret) clients)
      // {
        ${provisionedPeople} = {
          content = builtins.toJSON {
            persons.${secondUser} = {
              displayName = "Anika";
              mailAddresses = [ config.sops.placeholder."kanidm/second-user-email" ];
            };
            # Merged with the groups below (member lists are appended).
            groups =
              lib.genAttrs
                [
                  "alles-users"
                  "dawarich-users"
                  "grimmory-users"
                  "home-assistant-users"
                  "media"
                  "mealie-users"
                  "nextcloud-users"
                  "office-users"
                  "stricknani-users"
                  "trek-users"
                ]
                (_: {
                  members = [ secondUser ];
                });
          };
          owner = "kanidm";
          group = "kanidm";
          mode = "0400";
          restartUnits = [ "kanidm.service" ];
        };
      };

    # Provisioning has no account policy options, so set how long a sign-in
    # lasts here. The shortest value of a person's groups wins and the builtin
    # idm_all_accounts carries one (24 hours), so it is changed there. It
    # reaches the replica through replication.
    systemd.services.kanidm-session-policy = {
      description = "Set the Kanidm session length";
      after = [ "kanidm.service" ];
      requires = [ "kanidm.service" ];
      partOf = [ "kanidm.service" ];
      wantedBy = [
        "kanidm.service"
        "multi-user.target"
      ];
      environment = {
        HOME = "/run/kanidm-session-policy";
        # This server, not the load balancer: the recovered password has not
        # reached the replica yet.
        KANIDM_URL = config.services.kanidm.provision.instanceUrl;
        # Its certificate is for the public name, not localhost.
        KANIDM_ACCEPT_INVALID_CERTS = "true";
      };
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = "kanidm";
        Group = "kanidm";
        RuntimeDirectory = "kanidm-session-policy";
        RuntimeDirectoryMode = "0700";
        ExecStart = lib.getExe (
          pkgs.writeShellApplication {
            name = "kanidm-session-policy";
            runtimeInputs = [
              config.services.kanidm.package
              pkgs.jq
            ];
            text = ''
              KANIDM_PASSWORD="$(kanidmd scripting recover-account -c /etc/kanidm/server.toml idm_admin | jq -er .output)"
              export KANIDM_PASSWORD
              kanidm login -D idm_admin >/dev/null
              kanidm group account-policy auth-expiry idm_all_accounts ${toString sessionSeconds} -D idm_admin
              rm -rf "$HOME/.cache"
            '';
          }
        );
      };
    };

    # Authelia's old address: old bookmarks and links land on Kanidm.
    services.nginx.virtualHosts."auth.${config.domains.main}" = {
      enableACME = true;
      forceSSL = true;
      locations."/".return = "301 ${config.services.kanidm.server.settings.origin}/";
    };

    services.kanidm = {
      package = pkgs.kanidm_1_12.withSecretProvisioning;
      provision = {
        enable = true;
        extraJsonFile = config.sops.templates.${provisionedPeople}.path;
        persons = {
          ${config.mainUser.username} = {
            displayName = config.mainUser.fullName;
            mailAddresses = [ config.mainUser.email.personal ];
          };
          # Test account for AI agents: its only credential is a passkey in
          # rbw (entry "Kanidm (agent)"), used to check OIDC sign-ins end to end.
          # Kept out of admins; add it to an app's access group only to test it.
          agent = {
            displayName = "AI Agent";
            mailAddresses = [ "agent@${config.domains.main}" ];
          };
        };
        # Access is granted by group: a client without accessGroup and a gated
        # site without sso.kanidmGroup are for admins only. Further members
        # (other people) come from the private people.json above.
        groups =
          lib.genAttrs
            [
              # Owner only: the default for clients and gated sites, and the admin
              # role for apps that map one from a group claim (Mealie).
              "admins"
              "adbhub-users"
              "alles-users"
              "blobs-users"
              "browser-daemon-users"
              "circus-admin"
              "dawarich-users"
              # Bank data (Fava and Firefly III on fnuc): only the owner.
              "finance-users"
              # Fuffies, the finance app on fnuc: bank data, only the owner.
              "fuffies-users"
              "grimmory-users"
              "hermes-access"
              "home-assistant-users"
              "karakeep-users"
              "linkwarden-users"
              "maoline-users"
              # Media services for the household: Seerr.
              "media"
              "mealie-users"
              "monarch-admin"
              "netbox-users"
              "nextcloud-users"
              # print-scan-web from outside: the household.
              "office-users"
              "peek-users"
              "pinchflat-users"
              # postamt from outside (at home it needs no sign-in).
              "postamt-users"
              "rworker-users"
              "stricknani-users"
              "tdarr-users"
              # The agent conversations on fnuc: as good as a shell there. Never add
              # anyone but the owner.
              "tmux-harness-users"
              "trek-users"
            ]
            (_: {
              members = [ config.mainUser.username ];
            })
          # The agent test account (above) may sign in to these, so agents can
          # test the sign-in end to end.
          //
            lib.genAttrs
              [
                "adbhub-users"
                "browser-daemon-users"
                # only while the sign-in is being tested
                "fuffies-users"
                "grimmory-users"
                "maoline-users"
                "media"
                "rworker-users"
              ]
              (_: {
                members = [
                  config.mainUser.username
                  "agent"
                ];
              });
        systems.oauth2 =
          (lib.mapAttrs (
            name: client:
            {
              inherit (client) displayName;
              originLanding = client.landing;
              originUrl =
                let
                  redirect = client.landing + client.callback;
                in
                if client ? extraRedirects then [ redirect ] ++ client.extraRedirects else redirect;
              imageFile = if builtins.isAttrs client.icon then pkgs.fetchurl client.icon else client.icon;
              public = client.public or false;
              allowInsecureClientDisablePkce = !client.pkce;
              preferShortUsername = !(client.spnUsername or false);
              enableLegacyCrypto = client.legacyCrypto or false;
              scopeMaps.${client.accessGroup or "admins"} = [
                "openid"
                "profile"
                "email"
              ]
              ++ lib.optional (client ? groupScope) client.groupScope;
            }
            // lib.optionalAttrs (client ? secret) {
              basicSecretFile = config.sops.templates.${secretName name}.path;
            }
          ) clients)
          // portalOauth2;
      };

      portalApps = {
        fava-fnuc = {
          displayName = "Fava (fnuc)";
          accessGroup = "finance-users";
          landing = "https://fava.fnuc.${config.domains.vpn}";
        };
        firefly-fnuc = {
          displayName = "Firefly III (fnuc)";
          accessGroup = "finance-users";
          landing = "https://firefly.fnuc.${config.domains.vpn}";
        };
        smokeping-fnuc = {
          displayName = "Smokeping (fnuc)";
          landing = "https://smokeping.fnuc.${config.domains.vpn}";
          icon = smokepingIcon;
        };
        smokeping-lrz = {
          displayName = "Smokeping (lrz)";
          landing = "https://smokeping.lrz.${config.domains.vpn}";
          icon = smokepingIcon;
        };
        syncthing-fnuc = {
          displayName = "Syncthing (fnuc)";
          landing = "https://syncthing.fnuc.${config.domains.vpn}";
          icon = syncthingIcon;
        };
        syncthing-lrz = {
          displayName = "Syncthing (lrz)";
          landing = "https://syncthing.lrz.${config.domains.vpn}";
          icon = syncthingIcon;
        };
        syncthing-rofl-10 = {
          displayName = "Syncthing (rofl-10)";
          landing = "https://syncthing.rofl-10.${config.domains.vpn}";
          icon = syncthingIcon;
        };
        syncthing-rofl-wiit-01 = {
          displayName = "Syncthing (rofl-wiit-01)";
          landing = "https://syncthing.rofl-wiit-01.${config.domains.vpn}";
          icon = syncthingIcon;
        };
        vnc-fnuc = {
          displayName = "VNC (fnuc)";
          landing = "https://vnc.fnuc.${config.domains.vpn}";
          icon = vncIcon;
        };
        vnc-lrz = {
          displayName = "VNC (lrz)";
          landing = "https://vnc.lrz.${config.domains.vpn}";
          icon = vncIcon;
        };
      };
    };
  };
}
