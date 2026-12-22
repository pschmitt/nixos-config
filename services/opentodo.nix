{
  config,
  lib,
  pkgs,
  ...
}:
let
  host = "todo.${config.domains.main}";
  port = 32038;
  dataDir = "/mnt/data/srv/opentodo";
  backend = config.virtualisation.oci-containers.backend;
  # renovate: datasource=docker depName=ghcr.io/opentodoapp/opentodo depType=automerge
  version = "1.25.2";
  unit = config.virtualisation.oci-containers.containers.opentodo.serviceName;
  # `pull = "always"` makes every (re)start take a few seconds before the port
  # is open. Monit runs the check right after restarting the unit, so without
  # a grace period one failed check restarts the unit forever.
  startupGraceSeconds = 60;
  healthCheck = pkgs.writeShellApplication {
    name = "opentodo-health-check";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.systemd
    ];
    text = ''
      if status=$(curl --fail --silent --show-error --output /dev/null --write-out '%{http_code}' \
        --header 'X-Forwarded-For: 127.0.0.1' \
        http://127.0.0.1:${toString port}/healthz) && [[ "$status" == 200 ]]
      then
        exit 0
      fi

      active_since=$(systemctl show --property=ActiveEnterTimestamp --value ${unit}.service)
      if [[ -n "$active_since" ]] &&
        (( $(date +%s) - $(date --date "$active_since" +%s) < ${toString startupGraceSeconds} ))
      then
        echo "${unit} started less than ${toString startupGraceSeconds}s ago, still starting" >&2
        exit 0
      fi

      exit 1
    '';
  };
in
{
  systemd.tmpfiles.rules = [
    "d ${dataDir} 0700 65532 65532 - -"
  ];

  systemd.services."${backend}-opentodo" = {
    restartIfChanged = true;
    restartTriggers = [ version ];
  };

  services.kanidm.provision = {
    groups.opentodo-access.members = [ config.mainUser.username ];
    systems.oauth2.opentodo = {
      displayName = "OpenTodo";
      imageFile = pkgs.fetchurl {
        url = "https://raw.githubusercontent.com/OpenTodoApp/OpenTodo/d7d46dcfac423f43acce8ed7cc0421d5f45e7d15/web/public/favicon.svg";
        hash = "sha256-/nQlxYhjZ17f50G5SDUiEoev7jpARFOdoTJqRSA5bv0=";
      };
      public = true;
      originUrl = "https://${host}/api/v1/auth/oidc/callback";
      originLanding = "https://${host}";
      scopeMaps.opentodo-access = [
        "openid"
        "profile"
        "email"
      ];
    };
  };

  virtualisation.oci-containers.containers.opentodo = {
    image = "ghcr.io/opentodoapp/opentodo:${version}";
    pull = "always";
    environment = {
      OPENTODO_BASE_URL = "https://${host}";
      OPENTODO_SETUP_CODE = "required";
      OPENTODO_OIDC_ISSUER = "${config.services.kanidm.server.settings.origin}/oauth2/openid/opentodo";
      OPENTODO_OIDC_CLIENT_ID = "opentodo";
      OPENTODO_OIDC_DISPLAY_NAME = "Kanidm";
    };
    ports = [ "127.0.0.1:${toString port}:8080" ];
    volumes = [ "${dataDir}:/data" ];
    extraOptions = [
      "--security-opt=no-new-privileges:true"
      "--cap-drop=ALL"
    ];
  };

  services.containerServices.services.opentodo = {
    inherit port;
    hosts = [ host ];
    monitoring = {
      program = lib.getExe healthCheck;
      restart.systemdUnit = unit;
    };
  };
}
