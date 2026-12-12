{
  config,
  lib,
  pkgs,
  ...
}:
let
  host = "id.${config.domains.main}";
  origin = "https://${host}";
  listen = "127.0.0.1:8443";
  certificate = config.security.acme.certs.${host};
  hermesUrl = "https://hermes.${config.domains.main}";
  clients = {
    alles = {
      displayName = "alles";
      landing = "https://alles.${config.domains.main}";
      callback = "/auth/callback";
      secret = "alles/oidc/clientSecret";
      pkce = true;
      groupScope = "groups";
      legacyCrypto = true;
    };
    dawarich = {
      displayName = "Dawarich";
      landing = "https://dawarich.${config.domains.main}";
      callback = "/users/auth/openid_connect/callback";
      secret = "compose/dawarich/oidc-client-secret";
      pkce = false;
    };
    endurain = {
      displayName = "Endurain";
      landing = "https://endurain.${config.domains.main}";
      callback = "/api/v1/public/idp/callback/kanidm";
      secret = "kanidm/endurain-client-secret";
      pkce = true;
    };
    nextcloud = {
      displayName = "Nextcloud";
      landing = "https://c.${config.domains.main}";
      callback = "/apps/user_oidc/code";
      secret = "nextcloud/oidc-client-secret";
      pkce = true;
      groupScope = "groups_name";
    };
    trek = {
      displayName = "TREK";
      landing = "https://trek.${config.domains.main}";
      callback = "/api/auth/oidc/callback";
      secret = "trek/oidc-client-secret";
      pkce = true;
      groupScope = "groups_name";
    };
    wallos = {
      displayName = "Wallos";
      landing = "https://subs.${config.domains.main}";
      callback = "/index.php";
      secret = "wallos/oidc-client-secret";
      pkce = false;
    };
  };
  secretName = name: "kanidm/oauth2/${name}";
  provisionedPeople = "kanidm/people.json";
  secondUser = config.sops.placeholder."kanidm/second-user";
in
{
  imports = [ ./kanidm-icons.nix ];

  sops.secrets = {
    "kanidm/endurain-client-secret" = config.sops.mkHostSecret { };
    "kanidm/second-user" = config.sops.mkHostSecret { };
    "kanidm/second-user-email" = config.sops.mkHostSecret { };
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
    ) clients
    // {
      ${provisionedPeople} = {
        content = builtins.toJSON {
          persons.${secondUser} = {
            displayName = "Anika";
            mailAddresses = [ config.sops.placeholder."kanidm/second-user-email" ];
          };
        };
        owner = "kanidm";
        group = "kanidm";
        mode = "0400";
        restartUnits = [ "kanidm.service" ];
      };
    };

  services.kanidm = {
    package = pkgs.kanidm_1_12.withSecretProvisioning;
    server = {
      enable = true;
      settings = {
        domain = host;
        inherit origin;
        bindaddress = listen;
        tls_chain = "${certificate.directory}/fullchain.pem";
        tls_key = "${certificate.directory}/key.pem";
        http_client_address_info.x-forward-for = [ "127.0.0.1" ];
        online_backup.versions = 7;
      };
    };
    client = {
      enable = true;
      settings.uri = origin;
    };
    provision = {
      enable = true;
      extraJsonFile = config.sops.templates.${provisionedPeople}.path;
      persons.${config.mainUser.username} = {
        displayName = config.mainUser.fullName;
        mailAddresses = [ config.mainUser.email.personal ];
      };
      groups.hermes-access.members = [ config.mainUser.username ];
      systems.oauth2 =
        lib.mapAttrs (name: client: {
          inherit (client) displayName;
          originLanding = client.landing;
          originUrl = client.landing + client.callback;
          basicSecretFile = config.sops.templates.${secretName name}.path;
          allowInsecureClientDisablePkce = !client.pkce;
          preferShortUsername = true;
          enableLegacyCrypto = client.legacyCrypto or false;
          scopeMaps.idm_all_persons = [
            "openid"
            "profile"
            "email"
          ]
          ++ lib.optional (client ? groupScope) client.groupScope;
        }) clients
        // {
          hermes = {
            displayName = "Hermes";
            public = true;
            originUrl = "${hermesUrl}/auth/callback";
            originLanding = hermesUrl;
            scopeMaps.hermes-access = [
              "openid"
              "profile"
              "email"
            ];
          };
        };
    };
  };

  security.acme.certs.${host} = {
    group = "kanidm-tls";
    reloadServices = [ "kanidm.service" ];
  };
  users.groups.kanidm-tls = { };
  systemd.services.nginx.serviceConfig.SupplementaryGroups = [ certificate.group ];
  systemd.services.kanidm = {
    after = [ "acme-${host}.service" ];
    wants = [ "acme-${host}.service" ];
    serviceConfig.SupplementaryGroups = [ certificate.group ];
  };

  services.nginx.virtualHosts.${host} = {
    enableACME = true;
    forceSSL = true;
    # Credential enrollment links carry a one-time token in the query string.
    extraConfig = "access_log off;";
    locations."/" = {
      proxyPass = "https://${listen}";
      recommendedProxySettings = false;
      extraConfig = ''
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_ssl_name ${host};
        proxy_ssl_server_name on;
        proxy_ssl_trusted_certificate ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt;
        proxy_ssl_verify on;
        proxy_ssl_verify_depth 3;
      '';
    };
  };
}
