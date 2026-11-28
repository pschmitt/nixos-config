{
  config,
  lib,
  ...
}:
let
  backend = config.virtualisation.oci-containers.backend;
  networkUnits = map (n: config.virtualisation.oci-containers.ensureNetworks.${n}.unit) [
    "dawarich_dawarich"
  ];
  # renovate: datasource=docker depName=freikin/dawarich
  dawarichVersion = "1.23.0";
  # renovate: datasource=docker depName=redis
  redisVersion = "8.12.0-alpine";
  dawarichPort = 32927;
  dawarichContainerPort = 3000;
  units = map (name: "${backend}-${name}") [
    "dawarich"
    "dawarich-redis"
    "dawarich-sidekiq"
  ];
in
{
  sops.secrets = {
    "compose/dawarich/database-password" = config.sops.mkHostSecret {
      restartUnits = map (name: "${backend}-${name}.service") [
        "dawarich"
        "dawarich-sidekiq"
      ];
    };

    "compose/dawarich/oidc-client-id" = config.sops.mkHostSecret {
      restartUnits = map (name: "${backend}-${name}.service") [
        "dawarich"
        "dawarich-sidekiq"
      ];
    };

    "compose/dawarich/oidc-client-secret" = config.sops.mkHostSecret {
      restartUnits = map (name: "${backend}-${name}.service") [
        "dawarich"
        "dawarich-sidekiq"
      ];
    };
  };

  sops.templates = {
    "compose/dawarich.env".content = ''
      DATABASE_PASSWORD=${config.sops.placeholder."compose/dawarich/database-password"}
      OIDC_CLIENT_ID=${config.sops.placeholder."compose/dawarich/oidc-client-id"}
      OIDC_CLIENT_SECRET=${config.sops.placeholder."compose/dawarich/oidc-client-secret"}
      OIDC_ISSUER=https://auth.${config.domains.main}
      OIDC_REDIRECT_URI=https://dawarich.${config.domains.main}/users/auth/openid_connect/callback
      OIDC_PROVIDER_NAME=Authelia
      OIDC_AUTO_REGISTER=false
      ALLOW_EMAIL_PASSWORD_LOGIN=true
    '';
    "compose/dawarich-sidekiq.env".content = ''
      DATABASE_PASSWORD=${config.sops.placeholder."compose/dawarich/database-password"}
      OIDC_CLIENT_ID=${config.sops.placeholder."compose/dawarich/oidc-client-id"}
      OIDC_CLIENT_SECRET=${config.sops.placeholder."compose/dawarich/oidc-client-secret"}
      OIDC_ISSUER=https://auth.${config.domains.main}
      OIDC_REDIRECT_URI=https://dawarich.${config.domains.main}/users/auth/openid_connect/callback
      OIDC_PROVIDER_NAME=Authelia
      OIDC_AUTO_REGISTER=false
      ALLOW_EMAIL_PASSWORD_LOGIN=true
    '';
  };

  virtualisation.oci-containers.ensureNetworks.dawarich_dawarich = { };

  systemd.services = lib.genAttrs units (unit: {
    requires =
      networkUnits
      ++ lib.optionals (builtins.elem unit [
        "${backend}-dawarich"
        "${backend}-dawarich-sidekiq"
      ]) [ "postgresql.service" ];
    after =
      networkUnits
      ++ lib.optionals (builtins.elem unit [
        "${backend}-dawarich"
        "${backend}-dawarich-sidekiq"
      ]) [ "postgresql.service" ];
    restartIfChanged = true;
    restartTriggers =
      if
        builtins.elem unit [
          "${backend}-dawarich"
          "${backend}-dawarich-sidekiq"
        ]
      then
        [ dawarichVersion ]
      else
        [ redisVersion ];
  });

  services.postgresql = {
    enable = true;
    extensions = ps: [ ps.postgis ];
    ensureDatabases = [ "dawarich" ];
    ensureUsers = [
      {
        name = "dawarich";
        ensureDBOwnership = true;
      }
    ];
    # Both containers run as root; peer authentication maps that host UID to
    # the dedicated database role without exposing PostgreSQL on the network.
    authentication = lib.mkBefore "local dawarich dawarich peer map=dawarich\n";
    identMap = lib.mkAfter "dawarich root dawarich";
  };

  services.containerServices.services.dawarich = {
    port = dawarichPort;
    hosts = [
      "dawarich.${config.domains.main}"
      "location.${config.domains.main}"
    ];
    monitoring = {
      path = "/api/v1/health";
      restart.systemdUnit = "${backend}-dawarich.service";
    };
  };

  virtualisation.oci-containers.containers = {
    dawarich = {
      image = "freikin/dawarich:${dawarichVersion}";
      autoStart = true;
      dependsOn = [
        "dawarich-redis"
      ];
      cmd = [
        "bin/rails"
        "server"
        "-p"
        (toString dawarichContainerPort)
        "-b"
        "::"
      ];
      entrypoint = "web-entrypoint.sh";
      environment = {
        APPLICATION_HOSTS = "dawarich.brkn.lol,location.brkn.lol,127.0.0.1";
        APPLICATION_PROTOCOL = "http";
        DATABASE_HOST = "/run/postgresql";
        DATABASE_NAME = "dawarich";
        DATABASE_USERNAME = "dawarich";
        MIN_MINUTES_SPENT_IN_CITY = "60";
        PROMETHEUS_EXPORTER_ENABLED = "false";
        PROMETHEUS_EXPORTER_HOST = "0.0.0.0";
        PROMETHEUS_EXPORTER_PORT = "9394";
        RAILS_ENV = "development";
        REDIS_URL = "redis://dawarich_redis:6379";
        SELF_HOSTED = "true";
        STORE_GEODATA = "true";
        TIME_ZONE = "Europe/Berlin";
      };
      environmentFiles = [ config.sops.templates."compose/dawarich.env".path ];
      extraOptions = [
        "--health-cmd=wget -qO - http://127.0.0.1:${toString dawarichContainerPort}/api/v1/health | grep -q '\"status\"\\s*:\\s*\"ok\"'"
        "--health-interval=10s"
        "--health-timeout=10s"
        "--health-retries=30"
        "--health-start-period=30s"
      ];
      networks = [ "dawarich_dawarich" ];
      ports = [ "127.0.0.1:${toString dawarichPort}:${toString dawarichContainerPort}" ];
      volumes = [
        "/srv/dawarich/data/public:/var/app/public"
        "/srv/dawarich/data/watched:/var/app/tmp/imports/watched"
        "/srv/dawarich/data/storage:/var/app/storage"
        "/run/postgresql:/run/postgresql:ro"
      ];
    };

    dawarich-redis = {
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
      volumes = [ "/srv/dawarich/data/shared:/data" ];
    };

    dawarich-sidekiq = {
      image = "freikin/dawarich:${dawarichVersion}";
      autoStart = true;
      cmd = [ "sidekiq" ];
      dependsOn = [
        "dawarich"
        "dawarich-redis"
      ];
      entrypoint = "sidekiq-entrypoint.sh";
      environment = {
        APPLICATION_HOSTS = "localhost";
        APPLICATION_PROTOCOL = "http";
        BACKGROUND_PROCESSING_CONCURRENCY = "10";
        DATABASE_HOST = "/run/postgresql";
        DATABASE_NAME = "dawarich";
        DATABASE_USERNAME = "dawarich";
        PROMETHEUS_EXPORTER_ENABLED = "false";
        PROMETHEUS_EXPORTER_HOST = "dawarich";
        PROMETHEUS_EXPORTER_PORT = "9394";
        RAILS_ENV = "development";
        REDIS_URL = "redis://dawarich_redis:6379";
        SELF_HOSTED = "true";
        STORE_GEODATA = "true";
      };
      environmentFiles = [ config.sops.templates."compose/dawarich-sidekiq.env".path ];
      extraOptions = [
        "--health-cmd=pgrep -f sidekiq"
        "--health-interval=10s"
        "--health-timeout=10s"
        "--health-retries=30"
        "--health-start-period=30s"
      ];
      networks = [ "dawarich_dawarich" ];
      volumes = [
        "/srv/dawarich/data/public:/var/app/public"
        "/srv/dawarich/data/watched:/var/app/tmp/imports/watched"
        "/srv/dawarich/data/storage:/var/app/storage"
        "/run/postgresql:/run/postgresql:ro"
      ];
    };
  };
}
