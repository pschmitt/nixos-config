# Copies recent scans to where Hermes may read them (the scans MCP server).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (import ./common.nix { inherit config; }) scansInbox scansMaxAgeHours scansSource;
  hermesScansInbox = pkgs.writeShellApplication {
    name = "hermes-scans-inbox";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
    ];
    text = builtins.readFile ../scripts/hermes-scans-inbox.sh;
  };
in
{
  systemd = {
    services = {
      hermes-scans-inbox = {
        description = "Copy recent scans for Hermes";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.escapeShellArgs [
            (lib.getExe hermesScansInbox)
            scansSource
            scansInbox
            (toString (scansMaxAgeHours * 60))
          ];
          User = config.services.syncthing.user;
          Group = "hermes-scans";
          PrivateTmp = true;
          ProtectHome = true;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          StateDirectory = "hermes-scans-inbox";
          StateDirectoryMode = "2750";
        };
      };
    };

    paths.hermes-scans-inbox = {
      description = "Copy new scans for Hermes";
      wantedBy = [ "paths.target" ];
      pathConfig.PathModified = scansSource;
    };
    timers.hermes-scans-inbox = {
      description = "Drop Hermes' copies of old scans";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnUnitActiveSec = "15min";
      };
    };

    tmpfiles.rules = [
      "d ${scansInbox} 2750 ${config.services.syncthing.user} hermes-scans - -"
    ];
  };

  users.users.${config.services.hermes-agent.user}.extraGroups = [ "hermes-scans" ];
  users.groups.hermes-scans.gid = 2902;
}
