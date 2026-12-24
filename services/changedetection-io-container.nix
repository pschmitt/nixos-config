{
  config,
  lib,
  ...
}:
let
  dataDir = "/mnt/data/srv/changedetection-io";
  domain = "changes.${config.domains.main}";
  listenPort = 24264;
  playwrightPort = 24265;
  containerBackend = config.virtualisation.oci-containers.backend;
in
{
  virtualisation.oci-containers.containers.changedetection-io-playwright = {
    image = "dgtlmoon/sockpuppetbrowser:latest@sha256:6f681d418f1fb4215ce3720968790b63fdd2385a087bafd90e37a812f16e66da";
    autoStart = true;
    hostname = "changedetection-io-playwright";
    capabilities.SYS_ADMIN = true;
    environment = {
      SCREEN_WIDTH = "1920";
      SCREEN_HEIGHT = "1024";
      SCREEN_DEPTH = "16";
      MAX_CONCURRENT_CHROME_PROCESSES = "10";
    };
    ports = [ "127.0.0.1:${toString playwrightPort}:3000" ];
  };

  systemd.services.changedetection-io = {
    after = [ "${containerBackend}-changedetection-io-playwright.service" ];
    wants = [ "${containerBackend}-changedetection-io-playwright.service" ];
    # Never start on an empty datastore: it would look like all watches are gone.
    unitConfig.ConditionPathExists = "${dataDir}/changedetection.json";
    environment = {
      DISABLE_VERSION_CHECK = "true";
      PLAYWRIGHT_DRIVER_URL = "ws://127.0.0.1:${toString playwrightPort}";
    }
    // lib.optionalAttrs (config.time.timeZone != null) {
      TZ = config.time.timeZone;
    };
  };

  services = {
    changedetection-io = {
      enable = true;
      datastorePath = dataDir;
      listenAddress = "127.0.0.1";
      port = listenPort;
      baseURL = "https://${domain}";
      behindProxy = true;
    };

    containerServices.services.changedetection = {
      port = listenPort;
      hosts = [ domain ];
      monitoring.restart.systemdUnit = "changedetection-io.service";
    };
  };
}
