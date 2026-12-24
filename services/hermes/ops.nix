# The privileged operations Hermes may request: the root dispatcher that
# switches this host, and the sudo rule for the Home Assistant mount.
{
  config,
  pkgs,
  ...
}:
let
  inherit (import ./common.nix { inherit config; }) hermesNixFlakeDir;
  hermesOpsDir = "${config.services.hermes-agent.stateDir}/ops";
  hermesOpsDispatch = pkgs.writeShellApplication {
    name = "hermes-ops-dispatch";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
      pkgs.nix
      pkgs.nixos-rebuild
      pkgs.systemd
      pkgs.util-linux
    ];
    text = builtins.readFile ../scripts/hermes-ops-dispatch.sh;
  };
in
{
  security.sudo.extraRules = [
    {
      users = [ config.services.hermes-agent.user ];
      commands = [
        {
          command = "/run/current-system/sw/bin/hermes-mount-ha";
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];

  systemd = {
    services = {
      hermes-ops = {
        description = "Privileged operations requested by Hermes";
        environment = {
          HERMES_FLAKE_DIR = hermesNixFlakeDir;
          HERMES_GROUP = config.services.hermes-agent.group;
          HERMES_OPS_DIR = hermesOpsDir;
          HERMES_USER = config.services.hermes-agent.user;
          NIXOS_REBUILD = pkgs.nixos-rebuild;
        };
        serviceConfig = {
          Type = "oneshot";
          User = "root";
          Group = "root";
          ExecStart = "${hermesOpsDispatch}/bin/hermes-ops-dispatch";
          # This service intentionally performs the host switch as root. Keep
          # Hermes itself sandboxed and make this dispatcher the only privileged
          # operation path exposed to it.
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectHome = false;
          ProtectSystem = "off";
          TimeoutStartSec = "30min";
        };
      };
    };

    paths.hermes-ops = {
      description = "Watch for privileged operations requested by Hermes";
      wantedBy = [ "paths.target" ];
      pathConfig = {
        PathChanged = hermesOpsDir + "/request";
        Unit = "hermes-ops.service";
      };
    };

    tmpfiles.rules = [
      "d ${hermesOpsDir} 0700 ${config.services.hermes-agent.user} ${config.services.hermes-agent.group} - -"
    ];
  };
}
