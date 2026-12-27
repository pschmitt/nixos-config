# Shared Syncthing resource-limit options and config builders for both the
# NixOS system service (modules/syncthing/default.nix) and the Home Manager
# user service (modules/syncthing/home-manager/resource-limits.nix).
{ lib }:
{
  mkOptions =
    {
      defaultIoSchedulingClass ? "idle",
      defaultIoSchedulingPriority ? null,
    }:
    {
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
        default = defaultIoSchedulingClass;
        description = "I/O scheduling class for syncthing.service when resourceLimits.enable is true.";
      };

      ioSchedulingPriority = lib.mkOption {
        type = lib.types.nullOr (lib.types.ints.between 0 7);
        default = defaultIoSchedulingPriority;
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

      rescanInterval = lib.mkOption {
        type = lib.types.ints.positive;
        default = 6 * 60 * 60;
        description = ''
          Seconds between full rescans of a folder when resourceLimits.enable is
          true (Syncthing's default is 3600). The file watcher picks up changes
          within seconds; the full scan is only a safety net.
        '';
      };

      scanProgressInterval = lib.mkOption {
        type = lib.types.int;
        default = -1;
        description = "Seconds between scan progress updates when resourceLimits.enable is true; -1 turns progress tracking off, which saves CPU and memory.";
      };
    };

  folderAttrs =
    cfg:
    lib.optionalAttrs cfg.enable {
      inherit (cfg) hashers;
      rescanIntervalS = cfg.rescanInterval;
      scanProgressIntervalS = cfg.scanProgressInterval;
    };

  optionsAttrs =
    cfg:
    lib.optionalAttrs cfg.enable {
      inherit (cfg) maxFolderConcurrency;
    };

  serviceConfig =
    cfg:
    lib.mkIf cfg.enable (
      {
        Nice = cfg.nice;
        CPUWeight = cfg.cpuWeight;
        IOSchedulingClass = cfg.ioSchedulingClass;
      }
      // lib.optionalAttrs (cfg.ioSchedulingPriority != null) {
        IOSchedulingPriority = cfg.ioSchedulingPriority;
      }
      // lib.optionalAttrs (cfg.cpuQuota != null) {
        CPUQuota = cfg.cpuQuota;
      }
    );
}
