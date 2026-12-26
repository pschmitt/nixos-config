{
  config,
  lib,
  pkgs,
  ...
}:

let
  rcloneConfigSeed = config.sops.secrets."rclone/config".path;
  rcloneConfig = "/var/lib/rclone/rclone.conf";
  rcloneConfigInit = pkgs.writeShellApplication {
    name = "rclone-config-init";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.util-linux
    ];
    text = builtins.readFile ./scripts/rclone-config-init.sh;
  };
  rcloneBisyncDocuments = pkgs.writeShellApplication {
    name = "rclone-bisync-documents";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.jq
      pkgs.procps
      pkgs.rclone
      pkgs.util-linux
    ];
    text = builtins.readFile ./scripts/rclone-bisync-documents.sh;
  };

  bisyncCmd =
    package: extraArgs:
    lib.concatStringsSep " " (
      [
        "${package}/bin/${package.name}"
        "--config"
        (lib.escapeShellArg rcloneConfig)
      ]
      ++ extraArgs
    );
in
{
  sops.secrets."rclone/config" = config.sops.mkHostSecret {
    mode = "0600";
  };

  systemd = {
    services = {
      rclone-bisync-documents = {
        description = "Rclone bisync - Documents sync";
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];

        serviceConfig = {
          Type = "oneshot";
          StateDirectory = "rclone";
          StateDirectoryMode = "0700";
          CacheDirectory = "rclone";
          TimeoutStartSec = "3h";
          User = "root";
          ExecStartPre = [
            "${lib.getExe rcloneConfigInit} ${lib.escapeShellArg rcloneConfig} ${lib.escapeShellArg rcloneConfigSeed}"
          ];
        };

        script = bisyncCmd rcloneBisyncDocuments [ ];
      };

      rclone-bisync-documents-resync = {
        description = "Rclone bisync - Documents full resync";
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];

        serviceConfig = {
          Type = "oneshot";
          StateDirectory = "rclone";
          StateDirectoryMode = "0700";
          CacheDirectory = "rclone";
          TimeoutStartSec = "3h";
          User = "root";
          ExecStartPre = [
            "${lib.getExe rcloneConfigInit} ${lib.escapeShellArg rcloneConfig} ${lib.escapeShellArg rcloneConfigSeed}"
          ];
        };

        script = bisyncCmd rcloneBisyncDocuments [ "--resync" ];
      };
    };

    timers.rclone-bisync-documents = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "hourly";
        RandomizedDelaySec = "600"; # 10min
        Persistent = true;
      };
    };
  };
}
