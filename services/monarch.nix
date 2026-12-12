{
  config,
  inputs,
  pkgs,
  ...
}:
let
  domain = "monarch.${config.domains.main}";
  port = 8090;
in
{
  imports = [ inputs.monarch.nixosModules.default ];

  sops.secrets = {
    "monarch/admin/username" = config.sops.mkHostSecret { };
    "monarch/admin/password" = config.sops.mkHostSecret { };
    "monarch/admin/email" = config.sops.mkHostSecret { };
    "monarch/oidc/client-secret" = config.sops.mkHostSecret { };
    "monarch/homeassistant/password" = config.sops.mkHostSecret { };
    # shared: monit agents report with it (profiles/specializations/server/monit.nix)
    "monarch/collector/password" = { };
    # shared: monarchctl on the workstations and home servers uses it
    "monarch/cli/token" = { };
  };

  services.monarch = {
    enable = true;
    package = inputs.monarch.packages.${pkgs.stdenv.hostPlatform.system}.monarch;
    settings = {
      listen = "127.0.0.1:${toString port}";
      public_url = "https://${domain}";
      oidc = {
        # client registered in services/authelia.nix (oidc.yml template)
        issuer = "https://auth.${config.domains.main}";
        client_id = "monarch";
        display_name = "Authelia";
        admin_groups = [ "admin" ];
        # first sign-in adopts the local account with the same username
        link_local_users = true;
        # nobody else in Authelia gets in
        default_role = "none";
      };
    };
    oidc.clientSecretFile = config.sops.secrets."monarch/oidc/client-secret".path;
    nginx = {
      enable = true;
      inherit domain;
    };
    ensureUsers = [
      {
        # Home Assistant (mmonit integration, Monarch mode); the API token it
        # uses belongs to this account, operator allows service actions
        username = "homeassistant";
        role = "operator";
        passwordFile = config.sops.secrets."monarch/homeassistant/password".path;
      }
      {
        usernameFile = config.sops.secrets."monarch/admin/username".path;
        emailFile = config.sops.secrets."monarch/admin/email".path;
        role = "admin";
        passwordFile = config.sops.secrets."monarch/admin/password".path;
        apiTokens = [
          {
            name = "monarchctl";
            file = config.sops.secrets."monarch/cli/token".path;
          }
        ];
      }
      {
        username = "monit";
        role = "collector";
        passwordFile = config.sops.secrets."monarch/collector/password".path;
      }
    ];
  };
}
