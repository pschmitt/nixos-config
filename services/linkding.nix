{
  config,
  lib,
  pkgs,
  ...
}:
let
  backend = config.virtualisation.oci-containers.backend;
  # renovate: datasource=docker depName=proog/linkding-media-archiver depType=automerge
  mediaArchiverVersion = "v0.7.0";
  linkdingPort = 54653;
  dataDir = "/srv/linkding/data/native-linkding";

  # Match the extension and annoyances lists in the previous Plus image.
  ublockVersion = "2026.907.2003";
  ublockArchive = pkgs.fetchurl {
    url = "https://github.com/uBlockOrigin/uBOL-home/releases/download/${ublockVersion}/uBOLite_${ublockVersion}.chromium.zip";
    hash = "sha256-VrpvtyjMJyvKGTF5KxpKFZY+7eRVfqgp5TZ+hdYFfdk=";
  };
  ublock =
    pkgs.runCommand "linkding-ublock-origin-lite-${ublockVersion}"
      {
        nativeBuildInputs = [
          pkgs.jq
          pkgs.unzip
        ];
      }
      ''
        unzip -q ${ublockArchive} -d "$out"
        jq '(.declarative_net_request.rule_resources[] | select(.id == "annoyances-overlays" or .id == "annoyances-cookies" or .id == "annoyances-social" or .id == "annoyances-widgets" or .id == "annoyances-others")).enabled = true' \
          "$out/manifest.json" > "$out/manifest.tmp"
        mv "$out/manifest.tmp" "$out/manifest.json"
      '';
  singleFile = pkgs.writeShellApplication {
    name = "linkding-single-file";
    text = ''
      exec ${lib.getExe pkgs.single-file-cli} \
        --browser-executable-path=${lib.getExe pkgs.chromium} \
        --browser-args=${
          lib.escapeShellArg (
            builtins.toJSON [
              "--headless=new"
              "--user-data-dir=${dataDir}/chromium-profile"
              "--no-sandbox"
              "--disable-dev-shm-usage"
              "--load-extension=${ublock}"
            ]
          )
        } "$@"
    '';
  };
in
{
  sops = {
    secrets = {
      "compose/linkding/media-archiver-token" = config.sops.mkHostSecret {
        restartUnits = [ "${backend}-linkding-media-archiver.service" ];
      };
      "linkding/oidc-client-secret" = config.sops.mkHostSecret { };
    };
    templates = {
      "compose/linkding-media-archiver.env".content = ''
        LDMA_TOKEN=${config.sops.placeholder."compose/linkding/media-archiver-token"}
      '';
      "linkding-oidc.env".content = ''
        OIDC_RP_CLIENT_SECRET=${config.sops.placeholder."linkding/oidc-client-secret"}
      '';
    };
  };

  services.linkding = {
    enable = true;
    inherit dataDir;
    port = linkdingPort;
    environmentFile = config.sops.templates."linkding-oidc.env".path;
    settings = {
      LD_ENABLE_OIDC = "True";
      OIDC_OP_AUTHORIZATION_ENDPOINT = "${config.services.kanidm.server.settings.origin}/ui/oauth2";
      OIDC_OP_TOKEN_ENDPOINT = "${config.services.kanidm.server.settings.origin}/oauth2/token";
      OIDC_OP_USER_ENDPOINT = "${config.services.kanidm.server.settings.origin}/oauth2/openid/linkding/userinfo";
      OIDC_OP_JWKS_ENDPOINT = "${config.services.kanidm.server.settings.origin}/oauth2/openid/linkding/public_key.jwk";
      OIDC_RP_CLIENT_ID = "linkding";
      OIDC_RP_SCOPES = "openid email profile";
      LD_ENABLE_SNAPSHOTS = "True";
      LD_SINGLEFILE_PATH = lib.getExe singleFile;
      LD_SINGLEFILE_UBLOCK_OPTIONS = "";
    };
  };

  services.containerServices.services.linkding = {
    port = linkdingPort;
    hosts = [
      "ld.${config.domains.main}"
      "linkding.${config.domains.main}"
    ];
    monitoring.restart.systemdUnit = "linkding.service";
  };

  virtualisation.oci-containers.containers.linkding-media-archiver = {
    image = "proog/linkding-media-archiver:${mediaArchiverVersion}";
    autoStart = true;
    environment = {
      LDMA_BASEURL = "http://127.0.0.1:${toString linkdingPort}";
      LDMA_SCAN_INTERVAL = "3600";
      LDMA_TAGS = "video music youtube";
    };
    environmentFiles = [ config.sops.templates."compose/linkding-media-archiver.env".path ];
    extraOptions = [ "--network=host" ];
  };

  systemd.services."${backend}-linkding-media-archiver" = {
    requires = [ "linkding.service" ];
    after = [ "linkding.service" ];
    restartIfChanged = true;
    restartTriggers = [ mediaArchiverVersion ];
    # The archiver can start before the API is ready.
    serviceConfig.RestartSec = "10s";
  };
}
