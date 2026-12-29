{ config, lib, ... }:
let
  port = 23546;
  publicUrl = "https://linkwarden.${config.domains.main}";
  units = [
    "linkwarden.service"
    "linkwarden-worker.service"
  ];
in
{
  sops = {
    secrets = {
      "linkwarden/nextauth-secret" = config.sops.mkHostSecret { };
      "linkwarden/oidc-client-secret" = config.sops.mkHostSecret { };
    };
    templates."linkwarden.env" = {
      restartUnits = units;
      content = ''
        NEXTAUTH_SECRET=${config.sops.placeholder."linkwarden/nextauth-secret"}
        OIDC_CLIENT_SECRET=${config.sops.placeholder."linkwarden/oidc-client-secret"}
      '';
    };
  };

  # The module's state directory, on the data volume. The database is in the
  # shared PostgreSQL.
  fileSystems."/var/lib/linkwarden" = {
    device = "/mnt/data/srv/linkwarden";
    fsType = "none";
    options = [
      "bind"
      "x-systemd.requires-mounts-for=/mnt/data"
    ];
  };

  services = {
    # Search index only, rebuilt from the database when lost.
    meilisearch.enable = true;

    linkwarden = {
      enable = true;
      host = "127.0.0.1";
      inherit port;
      environmentFile = config.sops.templates."linkwarden.env".path;
      environment = {
        # The module's URL plus a small pool. Prisma's default grows with the
        # CPU count (33 per process here) and used up the shared PostgreSQL.
        DATABASE_URL = lib.mkForce "postgresql://linkwarden@localhost/linkwarden?host=/run/postgresql&connection_limit=5&pool_timeout=60";
        NEXTAUTH_URL = "${publicUrl}/api/v1/auth";
        # Registration stays off for passwords. A first Kanidm sign-in creates
        # the account, or links the one with the same email address.
        NEXT_PUBLIC_OIDC_ENABLED = "true";
        OIDC_CUSTOM_NAME = "Kanidm";
        OIDC_CLIENT_ID = "linkwarden";
        OIDC_WELLKNOWN_URL = "${config.services.kanidm.server.settings.origin}/oauth2/openid/linkwarden/.well-known/openid-configuration";
        # Megabytes, for uploaded page archives.
        NEXT_PUBLIC_MAX_FILE_BUFFER = "200";
        MEILI_HOST = "http://127.0.0.1:${toString config.services.meilisearch.listenPort}";
        # Linkwarden only uses Meilisearch when a key is set. The local
        # instance has no master key and ignores it.
        MEILI_MASTER_KEY = "unused";
      };
    };

    containerServices.services.linkwarden = {
      inherit port;
      hosts = [ "linkwarden.${config.domains.main}" ];
      monitoring.restart.systemdUnit = "linkwarden.service";
    };
  };
}
