{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.restic-remote;
  # One file per instance, written by each successful backup.
  stampDir = "/var/lib/restic-remote/last-success";

  instanceOptions = _: {
    options = {
      user = lib.mkOption {
        type = lib.types.str;
        default = "root";
        description = "SSH User";
      };

      host = lib.mkOption {
        type = lib.types.str;
        description = "SSH Host";
      };

      identityFile = lib.mkOption {
        type = lib.types.path;
        description = "Path to SSH private key";
      };

      timer = lib.mkOption {
        type = lib.types.str;
        default = "daily";
        description = "Systemd timer schedule (OnCalendar)";
      };

      environmentFile = lib.mkOption {
        type = lib.types.path;
        description = "File containing secrets (env vars). Should include RESTIC_REPOSITORY, RESTIC_PASSWORD and AWS credentials.";
      };

      repositoryFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Path to file containing restic repository URL. If null, RESTIC_REPOSITORY must be set in environmentFile.";
      };

      exclude = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Paths to exclude from backup";
      };

      pruneOpts = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [
          "--keep-last 5"
          "--keep-daily 1"
          "--keep-weekly 2"
          "--keep-monthly 3"
          "--keep-yearly 10"
          "--keep-within 14d"
        ];
        description = "Prune options for restic";
      };

      extraOptions = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Extra options to pass to restic";
      };

      maxAge = lib.mkOption {
        type = lib.types.str;
        default = "48 hours";
        description = "Monit alerts when the last successful backup is older than this (a Monit time, e.g. \"48 hours\").";
      };

      checkin.enable = lib.mkEnableOption ''
        Monarch check-in pings after each run (the ping URL is the host secret
        restic-remote/NAME/checkin-url)'';
    };
  };
in
{
  options.services.restic-remote = {
    enable = lib.mkEnableOption "restic-remote backup service";

    instances = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule instanceOptions);
      default = { };
      description = "Backup instances";
    };
  };

  config = lib.mkIf cfg.enable {
    # Secrets configuration
    sops.secrets = lib.mkMerge (
      lib.mapAttrsToList (name: instance: {
        "restic-remote/${name}/env" = config.sops.mkHostSecret {
        };
        "restic-remote/${name}/sshkey" = config.sops.mkHostSecret {
        };
        "restic-remote/${name}/checkin-url" = lib.mkIf instance.checkin.enable (
          config.sops.mkHostSecret { }
        );
      }) cfg.instances
    );

    environment.systemPackages = [ pkgs.restic ];

    services = {
      sshfs.mounts = lib.mapAttrs (name: instance: {
        mountPoint = "/var/lib/restic-remote/mounts/${name}";
        inherit (instance)
          host
          user
          ;
        deviceTimeout = "30s";
        mountTimeout = "30s";
        extraOptions = [
          "IdentityFile=${instance.identityFile}"
          "UserKnownHostsFile=/dev/null"
          "ServerAliveInterval=10"
          "BatchMode=yes"
          "PasswordAuthentication=no"
          # "StrictHostKeyChecking=no"
        ];
      }) cfg.instances;

      restic.backups = lib.mapAttrs' (
        name: instance:
        let
          mountDir = "/var/lib/restic-remote/mounts/${name}";
          # Back up the mount directory itself (which contains the entire remote filesystem)
          backupPaths = [ mountDir ];
          # Translate remote excludes to mount-relative paths
          excludePaths = map (p: "${mountDir}${p}") instance.exclude;

        in
        lib.nameValuePair name (
          {
            inherit (instance)
              pruneOpts
              extraOptions
              environmentFile
              ;
            paths = backupPaths;
            exclude = excludePaths;

            extraBackupArgs = [
              "--host"
              instance.host
            ];

            timerConfig = {
              OnCalendar = instance.timer;
              RandomizedDelaySec = "600";
              Persistent = true;
            };

            backupPrepareCommand = ''
              # Ensure mount directory exists
              mkdir -p ${mountDir}

              # Wait for mount to be ready (automount should handle this)
              for i in {1..30}; do
                if ${pkgs.util-linux}/bin/mountpoint -q ${mountDir}
                then
                  echo "Mount ${mountDir} is ready"
                  break
                fi
                echo "Waiting for mount ${mountDir}... ($i/30)"
                # Trigger automount by accessing the directory
                ls ${mountDir} > /dev/null 2>&1 || true
                sleep 2
              done

              if ! ${pkgs.util-linux}/bin/mountpoint -q ${mountDir}
              then
                echo "ERROR: Mount ${mountDir} is not available after 60 seconds"
                exit 1
              fi
            '';

            # Runs after failed runs too: only a success renews the stamp that
            # the Monit check below watches.
            backupCleanupCommand = ''
              if [ "''${SERVICE_RESULT:-}" = success ]; then
                ${pkgs.coreutils}/bin/date +%s > ${stampDir}/${name}
              fi
            ''
            + lib.optionalString instance.checkin.enable ''
              checkin_suffix=/fail
              if [ "''${SERVICE_RESULT:-}" = success ]; then
                checkin_suffix=
              fi
              # The URL is a secret: pass it on stdin, not in the arguments.
              ${pkgs.coreutils}/bin/printf 'url = "%s%s"\n' \
                "$(${pkgs.coreutils}/bin/cat ${
                  config.sops.secrets."restic-remote/${name}/checkin-url".path
                })" "$checkin_suffix" \
                | ${pkgs.curl}/bin/curl -fsSL -m 10 --retry 5 -X POST -o /dev/null \
                  -H "Content-Type: text/plain" \
                  --data "restic-remote ${name}: ''${SERVICE_RESULT:-unknown}" \
                  --config - || true
            '';
          }
          // lib.optionalAttrs (instance.repositoryFile != null) {
            inherit (instance) repositoryFile;
          }
        )
      ) cfg.instances;

      # A failed run shows in the "systemd services" check; this one notices
      # a backup that stopped succeeding or running at all.
      monit.checks = lib.mapAttrs' (
        name: instance:
        lib.nameValuePair "restic-remote ${name}" {
          type = "file";
          path = "${stampDir}/${name}";
          group = "backup";
          conditions = ''
            if does not exist then alert
            if timestamp > ${instance.maxAge} then alert
          '';
        }
      ) cfg.instances;
    };

    systemd.services = lib.mapAttrs' (
      name: _instance:
      lib.nameValuePair "restic-backups-${name}" {
        serviceConfig.TimeoutStartSec = "4h";
      }
    ) cfg.instances;

    systemd.tmpfiles.rules = [ "d ${stampDir} 0755 root root -" ];

  };
}
