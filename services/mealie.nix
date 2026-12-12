{ config, pkgs, ... }:
let
  mealieHost = "nom.${config.domains.main}";
  mealiePort = 63254;
  syncwichAssetLinks = pkgs.writeText "syncwich-assetlinks.json" (
    builtins.toJSON [
      {
        relation = [ "delegate_permission/common.handle_all_urls" ];
        target = {
          namespace = "android_app";
          package_name = "dev.pschmitt.syncwich";
          sha256_cert_fingerprints = [
            "AE:03:2C:4E:C7:0B:D1:8E:29:48:3A:87:85:1A:F0:1A:DC:9F:D0:CF:48:E7:E8:4B:8A:54:7C:64:DF:47:21:A4"
          ];
        };
      }
    ]
  );
  # renovate: datasource=docker depName=ghcr.io/mealie-recipes/mealie
  mealieVersion = "v3.32.0";
in
{
  sops.secrets = {
    "mealie/openai-api-key" = config.sops.mkHostSecret {
      restartUnits = [ "${config.virtualisation.oci-containers.backend}-mealie.service" ];
    };
    # Shared with the Kanidm client (services/kanidm).
    "mealie/oidc-client-secret" = config.sops.mkHostSecret { };
  };
  sops.templates."mealie-oidc.env" = {
    content = ''
      OIDC_CLIENT_SECRET=${config.sops.placeholder."mealie/oidc-client-secret"}
    '';
    restartUnits = [ "${config.virtualisation.oci-containers.backend}-mealie.service" ];
  };

  virtualisation.oci-containers.containers.mealie = {
    image = "ghcr.io/mealie-recipes/mealie:${mealieVersion}";
    autoStart = true;
    ports = [
      "127.0.0.1:${toString mealiePort}:9000"
    ];
    volumes = [
      "/srv/mealie/data/mealie:/app/data"
    ];
    environment = {
      ALLOW_SIGNUP = "false";
      PUID = "1000";
      PGID = "1000";
      TZ = config.time.timeZone;
      BASE_URL = "https://${mealieHost}";
      # Sign-in through Kanidm. Existing accounts are matched by email; the
      # admin flag follows the "admins" group on every login.
      OIDC_AUTH_ENABLED = "true";
      OIDC_PROVIDER_NAME = "Kanidm";
      OIDC_CONFIGURATION_URL = "https://id.${config.domains.main}/oauth2/openid/mealie/.well-known/openid-configuration";
      OIDC_CLIENT_ID = "mealie";
      OIDC_SCOPES_OVERRIDE = "openid email profile groups_name";
      OIDC_USER_GROUP = "mealie-users";
      OIDC_ADMIN_GROUP = "admins";
      OIDC_SIGNUP_ENABLED = "false";
      OIDC_REMEMBER_ME = "true";
    };
    environmentFiles = [
      config.sops.secrets."mealie/openai-api-key".path
      config.sops.templates."mealie-oidc.env".path
    ];
    # extraOptions = [
    #   "--memory=1000m"
    # ];
  };

  # services.mealie = {
  #   enable = true;
  #   package = pkgs.master.mealie;
  #   listenAddress = "127.0.0.1";
  #   port = 9000;
  #   credentialsFile = config.sops.templates.mealieCredentials.path;
  # };

  services.containerServices.services.mealie = {
    port = mealiePort;
    hosts = [ mealieHost ];
    monitoring = {
      restart.systemdUnit = "${config.virtualisation.oci-containers.backend}-mealie.service";
      failCycles = 3;
      restartLimit = {
        restarts = 3;
        cycles = 15;
      };
    };
  };

  services.nginx.virtualHosts."${mealieHost}" = {
    locations."= /.well-known/assetlinks.json" = {
      alias = syncwichAssetLinks;
      extraConfig = ''
        default_type application/json;
        add_header Cache-Control "public, max-age=3600" always;
      '';
    };
  };

}
