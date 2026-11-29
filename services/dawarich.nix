{
  config,
  lib,
  pkgs,
  ...
}:
let
  dawarichUnits = [
    "dawarich-web.service"
    "dawarich-sidekiq-all.service"
  ];
  dawarichPort = 32927;
in
{
  fileSystems."/var/lib/dawarich" = {
    device = "/mnt/data/srv/dawarich/data/storage";
    fsType = "none";
    options = [
      "bind"
      "x-systemd.requires-mounts-for=/mnt/data"
    ];
  };

  fileSystems."/var/lib/redis-dawarich" = {
    device = "/mnt/data/srv/dawarich/data/shared";
    fsType = "none";
    options = [
      "bind"
      "x-systemd.requires-mounts-for=/mnt/data"
    ];
  };

  sops.secrets = {
    "compose/dawarich/oidc-client-id" = config.sops.mkHostSecret {
      restartUnits = dawarichUnits;
    };
    "compose/dawarich/oidc-client-secret" = config.sops.mkHostSecret {
      restartUnits = dawarichUnits;
    };
  };

  sops.templates."dawarich.env" = {
    restartUnits = dawarichUnits;
    content = ''
      OIDC_CLIENT_ID=${config.sops.placeholder."compose/dawarich/oidc-client-id"}
      OIDC_CLIENT_SECRET=${config.sops.placeholder."compose/dawarich/oidc-client-secret"}
      OIDC_ISSUER=https://auth.${config.domains.main}
      OIDC_REDIRECT_URI=https://dawarich.${config.domains.main}/users/auth/openid_connect/callback
      OIDC_PROVIDER_NAME=Authelia
      OIDC_AUTO_REGISTER=false
      ALLOW_EMAIL_PASSWORD_LOGIN=true
    '';
  };

  services = {
    dawarich = {
      enable = true;
      configureNginx = false;
      localDomain = "dawarich.${config.domains.main}";
      webPort = dawarichPort;
      sidekiqThreads = 10;
      secretKeyBaseFile = "/var/lib/dawarich/secrets/secret-key-base";
      extraEnvFiles = [ config.sops.templates."dawarich.env".path ];
      database.createLocally = false;
      environment = {
        APPLICATION_HOSTS = "dawarich.${config.domains.main},location.${config.domains.main},127.0.0.1,::1";
        DATABASE_USERNAME = "dawarich";
        MIN_MINUTES_SPENT_IN_CITY = "60";
        PROMETHEUS_EXPORTER_ENABLED = "false";
      };
    };

    postgresql = {
      enable = true;
      extensions = ps: [ ps.postgis ];
      ensureDatabases = [ "dawarich" ];
      ensureUsers = [
        {
          name = "dawarich";
          ensureDBOwnership = true;
        }
      ];
      authentication = lib.mkBefore "local dawarich dawarich peer map=dawarich\n";
      identMap = lib.mkAfter ''
        dawarich root dawarich
        dawarich dawarich dawarich
      '';
    };

    containerServices.services.dawarich = {
      port = dawarichPort;
      hosts = [
        "dawarich.${config.domains.main}"
        "location.${config.domains.main}"
      ];
      monitoring = {
        path = "/api/v1/health";
        restart.systemdUnit = "dawarich-web.service";
      };
    };
  };

  systemd.services = {
    # The NixOS Redis module selects one package globally. Override only this
    # instance so the other Redis services on the host retain their versions.
    redis-dawarich.serviceConfig.ExecStart = lib.mkForce "${pkgs.redis-dawarich}/bin/redis-server /var/lib/redis-dawarich/redis.conf";
    dawarich-init-db = {
      requires = [ "postgresql.service" ];
      after = [ "postgresql.service" ];
    };
  };
}
