{
  config,
  lib,
  ...
}:
let
  backend = config.virtualisation.oci-containers.backend;
  redisUnit = "${backend}-dawarich-redis.service";
  dawarichUnits = [
    "dawarich-web.service"
    "dawarich-sidekiq-all.service"
  ];
  # Keep the existing Redis until nixpkgs catches up with its running version.
  # renovate: datasource=docker depName=redis
  redisVersion = "8.12.0-alpine";
  redisPort = 16379;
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
      redis = {
        createLocally = false;
        host = "127.0.0.1";
        port = redisPort;
      };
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

  virtualisation.oci-containers.ensureNetworks.dawarich_dawarich = { };
  virtualisation.oci-containers.containers.dawarich-redis = {
    image = "redis:${redisVersion}";
    autoStart = true;
    cmd = [ "redis-server" ];
    extraOptions = [
      "--network-alias=dawarich_redis"
      "--health-cmd=redis-cli --raw incr ping"
      "--health-interval=10s"
      "--health-timeout=10s"
      "--health-retries=5"
      "--health-start-period=30s"
    ];
    networks = [ "dawarich_dawarich" ];
    ports = [ "127.0.0.1:${toString redisPort}:6379" ];
    volumes = [ "/srv/dawarich/data/shared:/data" ];
  };

  systemd.services = {
    "${backend}-dawarich-redis" = {
      requires = [ config.virtualisation.oci-containers.ensureNetworks.dawarich_dawarich.unit ];
      after = [ config.virtualisation.oci-containers.ensureNetworks.dawarich_dawarich.unit ];
      restartIfChanged = true;
      restartTriggers = [ redisVersion ];
    };
    dawarich-init-db = {
      requires = [
        "postgresql.service"
        redisUnit
      ];
      after = [
        "postgresql.service"
        redisUnit
      ];
    };
    dawarich-web = {
      requires = [ redisUnit ];
      after = [ redisUnit ];
    };
    dawarich-sidekiq-all = {
      requires = [ redisUnit ];
      after = [ redisUnit ];
    };
  };
}
