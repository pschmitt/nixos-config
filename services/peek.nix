# Peek parcel tracker (github.com/plhery/peek-delivery-tracker) with the
# minimal Supabase stack it needs, after upstream's compose.supabase.yaml:
# Postgres, Auth (GoTrue), PostgREST and a Kong gateway. Browsers reach the
# gateway on the same origin under /auth/v1/ and /rest/v1/.
{
  config,
  pkgs,
  ...
}:
let
  host = "peek.${config.domains.main}";
  origin = "https://${host}";
  port = 3098;
  gatewayPort = 3099;
  dataDir = "/mnt/data/srv/peek";
  networkName = "peek";

  backend = config.virtualisation.oci-containers.backend;
  runtimeBin = "${config.virtualisation.${backend}.package}/bin/${backend}";
  unit = name: "${backend}-${name}.service";
  containerNames = [
    "peek"
    "peek-db"
    "peek-auth"
    "peek-rest"
    "peek-gateway"
  ];

  # renovate: datasource=docker depName=ghcr.io/plhery/delivery-tracker
  peekVersion = "2026.12.20-nightly";
  # renovate: datasource=docker depName=supabase/postgres
  postgresVersion = "17.11.0.004";
  # renovate: datasource=docker depName=supabase/gotrue
  gotrueVersion = "v2.197.0";
  # renovate: datasource=docker depName=postgrest/postgrest
  postgrestVersion = "v14.18";
  # renovate: datasource=docker depName=kong/kong
  kongVersion = "3.9.3";

  ph = config.sops.placeholder;
  secret = name: ph."peek/${name}";

  # Passwords of the roles Auth and PostgREST sign in as, set when the
  # database is first initialised (read from the container's environment).
  rolesSql = pkgs.writeText "peek-supabase-roles.sql" ''
    \set pgpass `echo "$POSTGRES_PASSWORD"`
    alter user authenticator with password :'pgpass';
    alter user supabase_auth_admin with password :'pgpass';
  '';

  kongService = name: path: url: plugins: {
    inherit name url plugins;
    routes = [
      {
        inherit name;
        strip_path = true;
        paths = [ path ];
      }
    ];
  };
  keyAuth = hide: [
    { name = "cors"; }
    {
      name = "key-auth";
      config.hide_credentials = hide;
    }
    {
      name = "acl";
      config = {
        hide_groups_header = true;
        allow = [
          "admin"
          "anon"
        ];
      };
    }
  ];
  kongConfig = {
    _format_version = "3.0";
    consumers = [
      {
        username = "anon";
        keyauth_credentials = [ { key = secret "supabase-publishable-key"; } ];
      }
      {
        username = "service_role";
        keyauth_credentials = [ { key = secret "supabase-service-role-key"; } ];
      }
    ];
    acls = [
      {
        consumer = "anon";
        group = "anon";
      }
      {
        consumer = "service_role";
        group = "admin";
      }
    ];
    services = [
      # The links in Auth's emails and the providers' returns carry no key.
      (kongService "auth-verify" "/auth/v1/verify" "http://peek-auth:9999/verify" [ { name = "cors"; } ])
      (kongService "auth-callback" "/auth/v1/callback" "http://peek-auth:9999/callback" [
        { name = "cors"; }
      ])
      (kongService "auth-authorize" "/auth/v1/authorize" "http://peek-auth:9999/authorize" [
        { name = "cors"; }
      ])
      (kongService "auth" "/auth/v1/" "http://peek-auth:9999/" (keyAuth false))
      (kongService "rest" "/rest/v1/" "http://peek-rest:3000/" (keyAuth true))
    ];
  };

  restartAll = map unit containerNames;
in
{
  systemd.tmpfiles.rules = [
    "d ${dataDir} 0750 root root - -"
    "d ${dataDir}/static-archive 0750 10001 10001 - -"
  ];

  sops = {
    secrets = builtins.listToAttrs (
      map
        (name: {
          name = "peek/${name}";
          value = config.sops.mkHostSecret { restartUnits = restartAll; };
        })
        [
          "postgres-password"
          "jwt-secret"
          "supabase-publishable-key"
          "supabase-service-role-key"
          "vapid-public-key"
          "vapid-private-key"
          "counting-key"
        ]
    );

    templates = {
      "peek/db.env".content = ''
        POSTGRES_PASSWORD=${secret "postgres-password"}
        PGPASSWORD=${secret "postgres-password"}
        JWT_SECRET=${secret "jwt-secret"}
      '';
      "peek/auth.env".content = ''
        GOTRUE_DB_DATABASE_URL=postgres://supabase_auth_admin:${secret "postgres-password"}@peek-db:5432/postgres
        GOTRUE_JWT_SECRET=${secret "jwt-secret"}
      '';
      "peek/rest.env".content = ''
        PGRST_DB_URI=postgres://authenticator:${secret "postgres-password"}@peek-db:5432/postgres
        PGRST_JWT_SECRET=${secret "jwt-secret"}
      '';
      "peek/gateway.env".content = ''
        KONG_DECLARATIVE_CONFIG_STRING=${builtins.toJSON kongConfig}
      '';
      "peek/app.env".content = ''
        SUPABASE_SERVICE_ROLE_KEY=${secret "supabase-service-role-key"}
        SUPABASE_PUBLISHABLE_KEY=${secret "supabase-publishable-key"}
        MIGRATION_DATABASE_URL=postgresql://postgres:${secret "postgres-password"}@peek-db:5432/postgres
        VAPID_PUBLIC_KEY=${secret "vapid-public-key"}
        VAPID_PRIVATE_KEY=${secret "vapid-private-key"}
        COUNTING_KEY=${secret "counting-key"}
      '';
    };
  };

  virtualisation.oci-containers.containers = {
    peek-db = {
      image = "supabase/postgres:${postgresVersion}";
      cmd = [
        "postgres"
        "-c"
        "config_file=/etc/postgresql/postgresql.conf"
        "-c"
        "log_min_messages=fatal"
      ];
      environment = {
        POSTGRES_HOST = "/var/run/postgresql";
        POSTGRES_PORT = "5432";
        PGPORT = "5432";
        POSTGRES_DB = "postgres";
        PGDATABASE = "postgres";
      };
      environmentFiles = [ config.sops.templates."peek/db.env".path ];
      volumes = [
        "${dataDir}/db:/var/lib/postgresql/data"
        "${rolesSql}:/docker-entrypoint-initdb.d/init-scripts/99-roles.sql:ro"
      ];
      networks = [ networkName ];
    };

    peek-auth = {
      image = "supabase/gotrue:${gotrueVersion}";
      dependsOn = [ "peek-db" ];
      environment = {
        GOTRUE_API_HOST = "0.0.0.0";
        GOTRUE_API_PORT = "9999";
        API_EXTERNAL_URL = origin;
        GOTRUE_DB_DRIVER = "postgres";
        GOTRUE_SITE_URL = origin;
        GOTRUE_URI_ALLOW_LIST = "${origin}/**";
        GOTRUE_DISABLE_SIGNUP = "false";
        GOTRUE_JWT_ADMIN_ROLES = "service_role";
        GOTRUE_JWT_AUD = "authenticated";
        GOTRUE_JWT_DEFAULT_GROUP_NAME = "authenticated";
        GOTRUE_JWT_EXP = "3600";
        GOTRUE_EXTERNAL_EMAIL_ENABLED = "true";
        GOTRUE_MAILER_AUTOCONFIRM = "false";
        GOTRUE_MAILER_URLPATHS_CONFIRMATION = "/auth/v1/verify";
        GOTRUE_MAILER_URLPATHS_RECOVERY = "/auth/v1/verify";
        GOTRUE_MAILER_URLPATHS_EMAIL_CHANGE = "/auth/v1/verify";
        GOTRUE_MAILER_TEMPLATES_MAGIC_LINK = "${origin}/auth-emails/magic-link.html";
        GOTRUE_MAILER_TEMPLATES_CONFIRMATION = "${origin}/auth-emails/magic-link.html";
      };
      environmentFiles = [ config.sops.templates."peek/auth.env".path ];
      networks = [ networkName ];
    };

    peek-rest = {
      image = "postgrest/postgrest:${postgrestVersion}";
      dependsOn = [ "peek-db" ];
      environment = {
        PGRST_DB_SCHEMAS = "public";
        PGRST_DB_ANON_ROLE = "anon";
      };
      environmentFiles = [ config.sops.templates."peek/rest.env".path ];
      networks = [ networkName ];
    };

    peek-gateway = {
      image = "kong/kong:${kongVersion}";
      dependsOn = [
        "peek-auth"
        "peek-rest"
      ];
      environment = {
        KONG_DATABASE = "off";
        KONG_DNS_ORDER = "LAST,A,CNAME";
        KONG_PLUGINS = "cors,key-auth,acl";
        KONG_NGINX_PROXY_PROXY_BUFFER_SIZE = "160k";
        KONG_NGINX_PROXY_PROXY_BUFFERS = "64 160k";
      };
      environmentFiles = [ config.sops.templates."peek/gateway.env".path ];
      ports = [ "127.0.0.1:${toString gatewayPort}:8000" ];
      networks = [ networkName ];
    };

    peek = {
      image = "ghcr.io/plhery/delivery-tracker:${peekVersion}";
      # Auth creates its tables first: Peek's refer to its users.
      dependsOn = [
        "peek-auth"
        "peek-gateway"
      ];
      environment = {
        SUPABASE_URL = "http://peek-gateway:8000";
        SUPABASE_PUBLIC_URL = origin;
        CANONICAL_ORIGIN = origin;
        AUTH_GOOGLE_ENABLED = "false";
        AUTH_APPLE_ENABLED = "false";
        AUTH_EMAIL_OTP_ENABLED = "true";
        MIGRATE_ON_START = "true";
      };
      environmentFiles = [ config.sops.templates."peek/app.env".path ];
      volumes = [ "${dataDir}/static-archive:/app/static-archive" ];
      ports = [ "127.0.0.1:${toString port}:3000" ];
      networks = [ networkName ];
      extraOptions = [ "--stop-timeout=30" ];
    };
  };

  systemd.services."${backend}-peek-db".preStart = ''
    ${runtimeBin} network inspect ${networkName} >/dev/null 2>&1 \
      || ${runtimeBin} network create ${networkName}
  '';

  services.nginx.virtualHosts.${host} = {
    sso.displayName = "Peek";
    locations = {
      "/auth/v1/".proxyPass = "http://127.0.0.1:${toString gatewayPort}";
      "/rest/v1/".proxyPass = "http://127.0.0.1:${toString gatewayPort}";
    };
  };

  services.containerServices.services.peek = {
    inherit port;
    hosts = [ host ];
    auth.enable = true;
    monitoring = {
      path = "/health/live";
      expectedHttpStatusCode = 200;
      restart.systemdUnit = config.virtualisation.oci-containers.containers.peek.serviceName;
    };
  };
}
