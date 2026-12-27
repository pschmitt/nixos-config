{
  config,
  hostname,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  rl = config.services.syncthing.resourceLimits;

  syncthingDevices = builtins.fromJSON (
    builtins.readFile (inputs.nixos-config-private.outPath + "/data/syncthing/devices.json")
  );
  otherDevices = lib.filterAttrs (name: _: name != hostname) syncthingDevices;
  vpnDomain = config.domains.vpn;
  mkAddresses = host: [
    "tcp://${host}.${vpnDomain}"
    "dynamic"
  ];

  deviceGroups = import (inputs.nixos-config-private.outPath + "/data/syncthing/device-groups.nix");
  personalDevices = lib.filter (d: otherDevices ? ${d}) (
    deviceGroups.servers ++ deviceGroups.laptops ++ deviceGroups.phones
  );
  documentsDevices = lib.filter (d: otherDevices ? ${d}) (
    deviceGroups.servers ++ deviceGroups.laptops ++ deviceGroups.phones ++ deviceGroups.documentsPhones
  );

  mkFolder =
    name: label: devices:
    {
      id = name;
      inherit label;
      path = "${config.home.homeDirectory}/${label}";
      inherit devices;
      type = "sendreceive";
      ignorePerms = false;
      ignorePatterns = [
        ".sync_*.db*"
        ".sync"
        ".sync-conflict-*"
        ".nextcloudsync.log"
      ];
    }
    // lib.optionalAttrs rl.enable {
      inherit (rl) hashers;
    };
in
{
  imports = [ ../../../../modules/syncthing/home-manager/tui.nix ];

  options.services.syncthing.resourceLimits = {
    enable = lib.mkEnableOption "low CPU/IO priority and concurrency limits for Syncthing";

    cpuQuota = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "50%";
      description = ''
        Optional systemd CPUQuota for the user syncthing.service (e.g. "50%" for
        half a single CPU core). When null, no hard CPU cap is applied.
      '';
    };

    nice = lib.mkOption {
      type = lib.types.int;
      default = 19;
      description = "Scheduling nice level for the user syncthing.service when resourceLimits.enable is true.";
    };

    cpuWeight = lib.mkOption {
      type = lib.types.int;
      default = 20;
      description = "Cgroup CPUWeight (1-10000, default 100) for the user syncthing.service when resourceLimits.enable is true.";
    };

    ioSchedulingClass = lib.mkOption {
      type = lib.types.enum [
        "idle"
        "best-effort"
        "realtime"
      ];
      default = "best-effort";
      description = "I/O scheduling class for the user syncthing.service (best-effort works unprivileged).";
    };

    ioSchedulingPriority = lib.mkOption {
      type = lib.types.nullOr (lib.types.ints.between 0 7);
      default = 7;
      description = "I/O scheduling priority (0-7, 7 is lowest) when ioSchedulingClass is best-effort or realtime.";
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

  config = {
    home.packages = [
      pkgs.syncthingtui
      pkgs.stui
    ];

    services.syncthing = {
      enable = true;
      # ~/.local/state/syncthing is also where the previous Fedora (dnf)
      # package kept its config -- the existing cert.pem/key.pem there are
      # picked up as-is, so this device keeps the id already registered in
      # the private Syncthing device registry instead of re-pairing as new.
      overrideDevices = true;
      overrideFolders = true;

      settings = {
        devices = lib.mapAttrs (host: device: {
          inherit (device) id;
          addresses = device.addresses or (mkAddresses host);
          introducer = device.introducer or false;
        }) otherDevices;

        folders = {
          documents = mkFolder "documents" "Documents" documentsDevices;
          music = mkFolder "music" "Music" personalDevices;
          pictures = mkFolder "pictures" "Pictures" personalDevices;
          backups = mkFolder "backups" "Backups" personalDevices;
        };

        gui = {
          address = "127.0.0.1:8384";
          insecureSkipHostcheck = true;
          user = "";
          password = "";
        };

        options = {
          urAccepted = -1;
          relaysEnabled = true;
        }
        // lib.optionalAttrs rl.enable {
          inherit (rl) maxFolderConcurrency;
        };
      };
    };

    systemd.user.services.syncthing.Service = lib.mkIf rl.enable (
      {
        Nice = rl.nice;
        CPUWeight = rl.cpuWeight;
        IOSchedulingClass = rl.ioSchedulingClass;
      }
      // lib.optionalAttrs (rl.ioSchedulingPriority != null) {
        IOSchedulingPriority = rl.ioSchedulingPriority;
      }
      // lib.optionalAttrs (rl.cpuQuota != null) {
        CPUQuota = rl.cpuQuota;
      }
    );
  };
}
