{ config, pkgs, ... }:
let
  port = 23547;
  publicUrl = "https://karakeep.${config.domains.main}";
  # Playwright's headless shell, the same build Linkwarden uses. nixpkgs'
  # Chromium 159 aborts about once a minute here (site_instance_impl.cc: Check
  # failed: has_site_), and every abort loses thumbnails.
  browsers = pkgs.playwright-driver.selectBrowsers {
    withChromiumHeadlessShell = true;
    withChromium = false;
    withFirefox = false;
    withWebkit = false;
    withFfmpeg = false;
  };
  browser = pkgs.writeShellScript "karakeep-headless-shell" ''
    exec ${browsers}/chromium_headless_shell-*/chrome-headless-shell-linux64/chrome-headless-shell "$@"
  '';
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
      browser = {
        exe = "${browser}";
        # 9222 is Chromium's default debugging port.
        port = 29222;
      };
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
        CRAWLER_NUM_WORKERS = "4";
        # The default of 5 seconds is too short for large saved pages.
        CRAWLER_SCREENSHOT_TIMEOUT_SEC = "30";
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
