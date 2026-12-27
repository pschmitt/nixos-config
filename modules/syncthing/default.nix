{ config, lib, ... }:

{
  options.services.syncthing.managed = {
    enable = lib.mkEnableOption "syncthing with declarative devices";

    server = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether this is the server instance";
    };

    folders = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            label = lib.mkOption {
              type = lib.types.str;
              description = "Human-readable folder label shown in the Syncthing GUI.";
            };
            dir = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Override path for this sync folder. Defaults to /var/lib/syncthing/<name> on server, ~/<label> on clients.";
            };
            devices = lib.mkOption {
              type = lib.types.nullOr (lib.types.listOf lib.types.str);
              default = null;
              description = "Device names (keys into services.syncthing.managed.devices) to share this folder with. Defaults to all other devices when null.";
            };
            type = lib.mkOption {
              type = lib.types.nullOr (
                lib.types.enum [
                  "sendreceive"
                  "sendonly"
                  "receiveonly"
                ]
              );
              default = null;
              description = "Override the Syncthing folder type. Defaults to receiveonly on the server and sendreceive on clients.";
            };
            mode = lib.mkOption {
              type = lib.types.strMatching "0[0-7]{3}";
              default = "0755";
              description = ''
                Mode of the folder's root directory on the server. The root is
                not a synced item, so Syncthing leaves it alone: a closed mode
                here keeps every other account out of the whole folder.
              '';
            };
            readers = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              description = "Further accounts that may read the folder on the server (an ACL on its root directory, next to `mode`).";
            };
          };
        }
      );
      default = { };
      description = "Syncthing folders to sync, keyed by folder id (e.g. \"documents\", \"music\").";
    };

    devices = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            id = lib.mkOption {
              type = lib.types.str;
              default = "";
              description = "Syncthing device ID";
            };
            addresses = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ "dynamic" ];
              description = "Addresses for this device";
            };
            introducer = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = "Whether this device is an introducer";
            };
          };
        }
      );
      default = { };
      description = "All syncthing devices in the network";
    };

    resourceLimits = {
      enable = lib.mkEnableOption "low CPU/IO priority and concurrency limits for Syncthing";

      cpuQuota = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "50%";
        description = ''
          Optional systemd CPUQuota for syncthing.service (e.g. "50%" for half
          a single CPU core). When null, no hard CPU cap is applied.
        '';
      };

      nice = lib.mkOption {
        type = lib.types.int;
        default = 19;
        description = "Scheduling nice level for syncthing.service when resourceLimits.enable is true.";
      };

      cpuWeight = lib.mkOption {
        type = lib.types.int;
        default = 20;
        description = "Cgroup CPUWeight (1-10000, default 100) for syncthing.service when resourceLimits.enable is true.";
      };

      ioSchedulingClass = lib.mkOption {
        type = lib.types.enum [
          "idle"
          "best-effort"
          "realtime"
        ];
        default = "idle";
        description = "I/O scheduling class for syncthing.service when resourceLimits.enable is true.";
      };

      maxFolderConcurrency = lib.mkOption {
        type = lib.types.int;
        default = 1;
        description = "Maximum number of folders scanned/synced concurrently when resourceLimits.enable is true.";
      };

      hashers = lib.mkOption {
        type = lib.types.int;
        default = 1;
        description = "Per-folder hashers count when resourceLimits.enable is true (Syncthing default 0 uses all cores).";
      };
    };
  };

  config =
    let
      cfg = config.services.syncthing.managed;
      currentHost = config.networking.hostName;
      otherDevices = lib.filterAttrs (name: _: name != currentHost) cfg.devices;
      syncthingUser = if cfg.server then "syncthing" else config.mainUser.username;

      folderPath =
        name: folder:
        if folder.dir != null then
          folder.dir
        else if cfg.server then
          "/var/lib/syncthing/${name}"
        else
          "${config.mainUser.homeDirectory}/${folder.label}";

      folderPaths = lib.mapAttrs folderPath cfg.folders;
    in
    lib.mkIf cfg.enable {
      services.syncthing = {
        enable = true;
        # Clients sync over NetBird and Tailscale, whose interfaces are trusted,
        # and dial out to the server for the rest.
        openDefaultPorts = cfg.server;
        user = syncthingUser;
        group = syncthingUser;
        dataDir = if cfg.server then "/var/lib/syncthing" else config.mainUser.homeDirectory;
        configDir =
          if cfg.server then
            "/var/lib/syncthing/.config/syncthing"
          else
            "${config.mainUser.homeDirectory}/.config/syncthing";
        overrideDevices = true;
        overrideFolders = true;

        settings = {
          devices = lib.mapAttrs' (
            name: device:
            lib.nameValuePair name {
              inherit (device) id addresses;
              introducer = device.introducer or false;
            }
          ) otherDevices;

          folders = lib.mapAttrs (
            name: folder:
            {
              id = name;
              inherit (folder) label;
              path = folderPaths.${name};
              devices =
                if folder.devices != null then
                  lib.filter (d: otherDevices ? ${d}) folder.devices
                else
                  lib.attrNames otherDevices;
              # Server should not be authoritative; it’s the backup/receiver by default.
              type =
                if folder.type != null then
                  folder.type
                else if cfg.server then
                  "receiveonly"
                else
                  "sendreceive";
              ignorePerms = false;

              # ignore files created by nextcloud desktop client
              ignorePatterns = [
                ".sync_*.db*"
                ".sync"
                ".sync-conflict-*"
                ".nextcloudsync.log"
              ];
            }
            // lib.optionalAttrs cfg.resourceLimits.enable {
              inherit (cfg.resourceLimits) hashers;
            }
          ) cfg.folders;

          gui = {
            # Authentication is handled by the reverse proxy on the server.
            user = "";
            password = "";
          }
          // lib.optionalAttrs cfg.server {
            address = "127.0.0.1:8384";
            # Required when accessing the GUI via reverse proxy with a different Host header.
            insecureSkipHostcheck = true;
          };

          options = {
            urAccepted = -1;
            relaysEnabled = true;
          }
          // lib.optionalAttrs cfg.resourceLimits.enable {
            inherit (cfg.resourceLimits) maxFolderConcurrency;
          };
        };
      };

      systemd.services.syncthing.serviceConfig = lib.mkIf cfg.resourceLimits.enable (
        {
          Nice = cfg.resourceLimits.nice;
          CPUWeight = cfg.resourceLimits.cpuWeight;
          IOSchedulingClass = cfg.resourceLimits.ioSchedulingClass;
        }
        // lib.optionalAttrs (cfg.resourceLimits.cpuQuota != null) {
          CPUQuota = cfg.resourceLimits.cpuQuota;
        }
      );

      systemd.tmpfiles.rules =
        let
          bits =
            digit:
            lib.elemAt [
              "---"
              "--x"
              "-w-"
              "-wx"
              "r--"
              "r-x"
              "rw-"
              "rwx"
            ] (lib.toInt digit);
          # The whole ACL (not "a+"), so a reader dropped from the list loses
          # its access on the next activation.
          acl =
            folder:
            let
              d = lib.stringToCharacters (lib.substring 1 3 folder.mode);
            in
            lib.concatStringsSep "," (
              [
                "user::${bits (lib.elemAt d 0)}"
                "group::${bits (lib.elemAt d 1)}"
                "other::${bits (lib.elemAt d 2)}"
              ]
              ++ map (u: "user:${u}:r-x") folder.readers
              ++ [ "mask::r-x" ]
            );
        in
        lib.optionals cfg.server (
          lib.concatLists (
            lib.mapAttrsToList (
              name: folder:
              [ "d ${folderPaths.${name}} ${folder.mode} syncthing syncthing -" ]
              ++ lib.optional (folder.readers != [ ]) "a ${folderPaths.${name}} - - - - ${acl folder}"
            ) cfg.folders
          )
        );
    };
}
