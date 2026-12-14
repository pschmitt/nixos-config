# Android Device Manager (github.com/trexx/android-device-manager): a web UI
# for the phones and tablets on fnuc (shell, files, apps, logcat, scrcpy),
# at adm.fnuc.<mesh domain>.
#
# - The UI is a static site. Upstream ships it only as a data-only image, so it
#   is copied out of that image and nginx serves the files.
# - The proxy relays the UI's WebSockets to fnuc's own adb server (the one
#   adb-proxy.nix runs on 127.0.0.1:5037), so the UI sees the same devices
#   as everything else on fnuc and there is no second adb server.
# - The SSO gate (Kanidm via oauth2-proxy) is the access control. The proxy
#   also requires a shared token: it is generated on fnuc on first start, and
#   nginx adds it to proxied requests and presets it, along with the proxy
#   URL, in the UI, so nothing has to be typed into the UI's Proxy section.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  # renovate: datasource=docker depName=ghcr.io/trexx/android-device-manager-proxy
  version = "3.0.2";
  webImage = "ghcr.io/trexx/android-device-manager-web:${version}";
  proxyImage = "ghcr.io/trexx/android-device-manager-proxy:${version}";
  proxyPort = 8081;

  stateDir = "/var/lib/android-device-manager";
  webRoot = "${stateDir}/web";
  # nginx includes every *.conf in its proxy/ (a glob, so a missing file is
  # no error) and serves preset.js
  nginxSnippetDir = "${stateDir}/nginx";
  tokenEnvFile = "${stateDir}/token.env";
  # uid of distroless' nonroot user, which the proxy image runs as
  proxyUid = 65532;

  backend = config.virtualisation.oci-containers.backend;

  allHosts = config.domains.meshHosts "adm";
  primaryHost = builtins.head allHosts;
  serverAliases = builtins.tail allHosts;
  allowedOrigins = builtins.concatStringsSep "," (map (h: "https://${h}") allHosts);

  setupScript = pkgs.writeShellApplication {
    name = "android-device-manager-setup";
    runtimeInputs = [
      config.virtualisation.docker.package
      pkgs.coreutils
      pkgs.openssl
      pkgs.systemd
    ];
    runtimeEnv = {
      ADM_VERSION = version;
      ADM_WEB_IMAGE = webImage;
      ADM_WEB_ROOT = webRoot;
      ADM_TOKEN_ENV_FILE = tokenEnvFile;
      ADM_NGINX_SNIPPET_DIR = nginxSnippetDir;
      ADM_NGINX_GROUP = config.services.nginx.group;
    };
    text = builtins.readFile ./scripts/android-device-manager-setup.sh;
  };
in
{
  systemd = {
    tmpfiles.rules = [
      "d ${stateDir} 0755 root root -"
      # Saved devices of the UI (BOOKMARKS_PATH)
      "d ${stateDir}/data 0750 ${toString proxyUid} ${toString proxyUid} -"
    ];

    services = {
      android-device-manager-setup = {
        description = "Prepare Android Device Manager (token, web UI)";
        after = [
          "network-online.target"
          "docker.service"
          "systemd-tmpfiles-setup.service"
        ];
        wants = [ "network-online.target" ];
        requires = [ "docker.service" ];
        before = [
          "nginx.service"
          "${backend}-android-device-manager.service"
        ];
        wantedBy = [ "multi-user.target" ];
        restartTriggers = [ version ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = lib.getExe setupScript;
        };
      };

      "${backend}-android-device-manager" = {
        after = [
          "android-device-manager-setup.service"
          "adb-server.service"
        ];
        requires = [ "android-device-manager-setup.service" ];
      };

      nginx = {
        after = [ "android-device-manager-setup.service" ];
        wants = [ "android-device-manager-setup.service" ];
      };
    };
  };

  virtualisation.oci-containers.containers.android-device-manager = {
    image = proxyImage;
    autoStart = true;
    environment = {
      LISTEN_ADDR = "127.0.0.1:${toString proxyPort}";
      # Use fnuc's adb server instead of starting one in the container
      START_ADB_SERVER = "0";
      ADB_SERVER_ADDR = "127.0.0.1:5037";
      ALLOWED_ORIGIN = allowedOrigins;
      BOOKMARKS_PATH = "/data/bookmarks.json";
      # Server mode and scrcpy open several connections per device
      MAX_CONNECTIONS = "64";
    };
    environmentFiles = [ tokenEnvFile ];
    volumes = [ "${stateDir}/data:/data" ];
    extraOptions = [
      # Reach fnuc's adb server on its loopback (and devices on the LAN)
      "--network=host"
      "--init"
    ];
  };

  services.nginx.virtualHosts."${primaryHost}" = {
    inherit serverAliases;
    enableACME = true;
    forceSSL = true;
    sso = {
      enable = true;
      displayName = "Android Device Manager";
      haIngressBypass = false;
    };

    root = webRoot;
    locations = {
      "/".extraConfig = ''
        try_files $uri $uri/ /index.html;
        # Presets the UI's proxy URL and token and connects to the adb server
        # (see the setup script). A plain script runs before the app's module.
        sub_filter '<script type="module"' '<script src="/adm-preset.js"></script><script type="module"';
        sub_filter_once on;
        # Always fetch the page anew: a cached copy may lack that script
        etag off;
        if_modified_since off;
        expires -1;
      '';

      "= /adm-preset.js".extraConfig = ''
        alias ${nginxSnippetDir}/preset.js;
        default_type application/javascript;
        etag off;
        if_modified_since off;
        expires -1;
      '';

      # The proxy's endpoints, on the UI's own origin: use the page's own URL
      # (wss://adm.fnuc.…) as the UI's "Proxy URL".
      "~ ^/(connect|adb-server|bookmarks)$" = {
        proxyPass = "http://127.0.0.1:${toString proxyPort}";
        proxyWebsockets = true;
        recommendedProxySettings = true;
        extraConfig = ''
          include ${nginxSnippetDir}/proxy/*.conf;
          # The proxy rejects requests without an allowed Origin, and browsers
          # leave it out of same-origin GETs (the UI's GET /bookmarks)
          set $adm_origin $http_origin;
          if ($adm_origin = "") {
            set $adm_origin "https://$host";
          }
          proxy_set_header Origin $adm_origin;
          # Shells, logcat and screen mirroring are long-lived
          proxy_read_timeout 1h;
          proxy_send_timeout 1h;
          proxy_buffering off;
        '';
      };
    };
  };

  services.monit.checks.android-device-manager = {
    type = "host";
    address = "127.0.0.1";
    group = "container-services";
    restartUnit = "${backend}-android-device-manager.service";
    conditions = ''
        with timeout 120 seconds
      if failed
        port ${toString proxyPort}
        protocol http
        request "/healthz"
        with timeout 30 seconds
        for 3 cycles
      then restart
      if 3 restarts within 15 cycles then alert
    '';
  };
}
