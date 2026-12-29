{ config, pkgs, ... }:
let
  port = 23547;
  publicUrl = "https://karakeep.${config.domains.main}";
in
{
  sops = {
    secrets."karakeep/oidc-client-secret" = config.sops.mkHostSecret { };
    templates."karakeep.env" = {
      restartUnits = [
        "karakeep-web.service"
        "karakeep-workers.service"
      ];
      content = ''
        OAUTH_CLIENT_SECRET=${config.sops.placeholder."karakeep/oidc-client-secret"}
      '';
    };
  };

  # The module's state directory (SQLite databases and assets), on the data
  # volume.
  fileSystems."/var/lib/karakeep" = {
    device = "/mnt/data/srv/karakeep";
    fsType = "none";
    options = [
      "bind"
      "x-systemd.requires-mounts-for=/mnt/data"
    ];
  };

  services = {
    karakeep = {
      enable = true;
      # The unstable pin builds it with a pnpm marked insecure and does not evaluate.
      package = pkgs.master.karakeep;
      # 9222 is Chromium's default debugging port.
      browser.port = 29222;
      environmentFile = config.sops.templates."karakeep.env".path;
      extraEnvironment = {
        PORT = toString port;
        HOSTNAME = "127.0.0.1";
        API_URL = "http://127.0.0.1:${toString port}";
        NEXTAUTH_URL = publicUrl;
        # Also stops new accounts through OIDC: a Kanidm sign-in only links the
        # existing account with the same email address.
        DISABLE_SIGNUPS = "true";
        DISABLE_NEW_RELEASE_CHECK = "true";
        OAUTH_WELLKNOWN_URL = "${config.services.kanidm.server.settings.origin}/oauth2/openid/karakeep/.well-known/openid-configuration";
        OAUTH_CLIENT_ID = "karakeep";
        OAUTH_PROVIDER_NAME = "Kanidm";
        OAUTH_ALLOW_DANGEROUS_EMAIL_ACCOUNT_LINKING = "true";
        CRAWLER_FULL_PAGE_ARCHIVE = "true";
        MAX_ASSET_SIZE_MB = "200";
      };
    };

    containerServices.services.karakeep = {
      inherit port;
      hosts = [ "karakeep.${config.domains.main}" ];
      monitoring.restart.systemdUnit = "karakeep-web.service";
    };
  };
}
