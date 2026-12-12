{
  config,
  lib,
  pkgs,
  ...
}:
let
  clients = {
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
    alles = {
      displayName = "Alles";
      landing = "https://alles.${config.domains.main}";
      callback = "/auth/callback";
      secret = "alles/oidc/clientSecret";
      pkce = true;
      groupScope = "groups";
      legacyCrypto = true;
      icon = {
        url = "https://raw.githubusercontent.com/pschmitt/alles/56fe468a4089c8aeb11130982e5d857ca879c003/web/icons/apple-touch-icon.png";
        hash = "sha256-6bomrUI0RyCM8ZsSOBSoy0uQvo4JUow0WffDyGv8L1I=";
      };
    };
    dawarich = {
      displayName = "Dawarich";
      landing = "https://dawarich.${config.domains.main}";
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
        url = "https://raw.githubusercontent.com/endurain-project/endurain/v0.21.2/frontend/public/apple-touch-icon.png";
        hash = "sha256-tNxm18ORWju8eGA3+kuqwp+mX1AkVmDzr1ySleIdCbM=";
      };
    };
    nextcloud = {
      displayName = "Nextcloud";
      landing = "https://c.${config.domains.main}";
      callback = "/apps/user_oidc/code";
      secret = "nextcloud/oidc-client-secret";
      pkce = true;
      groupScope = "groups_name";
      icon = {
        url = "https://raw.githubusercontent.com/nextcloud/server/v35.0.3/core/img/favicon-touch.png";
        hash = "sha256-iO4OxeaxypcXcuCQQpcljjHb+qXdPVQK7vwgCas3t/0=";
      };
    };
    trek = {
      displayName = "TREK";
      landing = "https://trek.${config.domains.main}";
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
in
{
  imports = [ ./server.nix ];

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
    ) (lib.filterAttrs (_: client: client ? secret) clients)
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
    provision = {
      enable = true;
      extraJsonFile = config.sops.templates.${provisionedPeople}.path;
      persons.${config.mainUser.username} = {
        displayName = config.mainUser.fullName;
        mailAddresses = [ config.mainUser.email.personal ];
      };
      groups.hermes-access.members = [ config.mainUser.username ];
      systems.oauth2 = lib.mapAttrs (
        name: client:
        {
          inherit (client) displayName;
          originLanding = client.landing;
          originUrl = client.landing + client.callback;
          imageFile = pkgs.fetchurl client.icon;
          public = client.public or false;
          allowInsecureClientDisablePkce = !client.pkce;
          preferShortUsername = !(client.spnUsername or false);
          enableLegacyCrypto = client.legacyCrypto or false;
          scopeMaps.${client.accessGroup or "idm_all_persons"} = [
            "openid"
            "profile"
            "email"
          ]
          ++ lib.optional (client ? groupScope) client.groupScope;
        }
        // lib.optionalAttrs (client ? secret) {
          basicSecretFile = config.sops.templates.${secretName name}.path;
        }
      ) clients;
    };
  };
}
