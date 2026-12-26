{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  domain = "monarch.${config.domains.main}";
  checkinHosts = [
    "ge2"
    "gk4"
    "turris" # pinged by its restic-remote backup
    "x13"
  ];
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
    # check-in tokens, shared with the hosts' restic/checkin-url and
    # restic-remote/NAME/checkin-url
    "monarch/checkins/gk4-restic" = config.sops.mkHostSecret { };
    "monarch/checkins/ge2-restic" = config.sops.mkHostSecret { };
    "monarch/checkins/turris-restic" = config.sops.mkHostSecret { };
    "monarch/checkins/x13-restic" = config.sops.mkHostSecret { };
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
        # client registered in services/kanidm/default.nix (rofl-10)
        issuer = "https://id.${config.domains.main}/oauth2/openid/monarch";
        client_id = "monarch";
        display_name = "Kanidm";
        # groups_name: short group names in the groups claim
        scopes = [
          "openid"
          "profile"
          "email"
          "groups_name"
        ];
        admin_groups = [ "monarch-admin" ];
        # first sign-in adopts the local account with the same username
        link_local_users = true;
        # nobody else in Kanidm gets in (the client is limited to monarch-admin anyway)
        default_role = "none";
      };
    };
    oidc.clientSecretFile = config.sops.secrets."monarch/oidc/client-secret".path;
    nginx = {
      enable = true;
      inherit domain;
    };
    # Declared check-ins (docs/rules.md in the monarch repo). The laptops
    # run no Monit; their restic backups check in with monarch-ping
    # (services/restic). Policy stays open: Monit agents may report any
    # service.
    rules = lib.concatMap (host: [
      ''check checkin "restic backup" on ${host}''
      "  every 2 days grace 1 day"
      ''with token file "/run/credentials/monarch.service/checkin-${host}-restic"''
    ]) checkinHosts;
    rulesCredentials = lib.genAttrs' checkinHosts (
      host:
      lib.nameValuePair "checkin-${host}-restic"
        config.sops.secrets."monarch/checkins/${host}-restic".path
    );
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
