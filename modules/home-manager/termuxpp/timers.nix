{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;

  # TermuxPP timer files (termuxpp docs/en/timers.md): one INI file per
  # timer in ~/.config/termuxpp/timers; Environment= repeats per variable.
  ini = pkgs.formats.ini { listsAsDuplicateKeys = true; };

  boolOrNull =
    description:
    mkOption {
      type = types.nullOr types.bool;
      default = null;
      inherit description;
    };

  timerModule =
    { name, config, ... }:
    {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Install this timer.";
        };
        description = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "Free text shown by `tpp timers`.";
        };
        schedule = mkOption {
          type = types.str;
          example = "Mon..Fri 08:30";
          description = ''
            When it runs: a cron expression or macro (`@daily`), `every
            DURATION`, or an OnCalendar subset. Times use Android's time zone.
          '';
        };
        persistent = boolOrNull "Run once after times missed while the phone was off or the app not running.";
        exact = boolOrNull "Exact alarm that wakes the device even in Doze (the app's default).";
        conditions = mkOption {
          type = types.attrsOf (types.either types.bool types.str);
          default = { };
          example = {
            Network = "unmetered";
            Charging = true;
          };
          description = ''
            The [Conditions] section (Network, Charging, BatteryNotLow,
            StorageNotLow, Idle). Any condition makes it a job that runs
            once they hold, at most every 15 minutes.
          '';
        };
        script = mkOption {
          type = types.nullOr types.lines;
          default = null;
          description = "Shell script to run; wrapped with writeShellApplication. Alternative to `command`.";
        };
        runtimeInputs = mkOption {
          type = types.listOf types.package;
          default = [ ];
          description = "Packages on the PATH of `script`.";
        };
        command = mkOption {
          type = types.str;
          description = "Command run with `sh -c` in the guest home. Set from `script` when that is given.";
        };
        timeout = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "1h";
          description = "Stop the command after this long (app default 10m, at most 24h).";
        };
        overlap = mkOption {
          type = types.nullOr (
            types.enum [
              "skip"
              "parallel"
            ]
          );
          default = null;
          description = "What happens when a run is due while the previous one still runs (app default skip).";
        };
        wakeLock = boolOrNull "Keep the device awake while the command runs (app default true).";
        environment = mkOption {
          type = types.attrsOf types.str;
          default = { };
          description = "Extra environment variables for the command.";
        };
      };

      config.command = lib.mkIf (config.script != null) (
        lib.getExe (
          pkgs.writeShellApplication {
            name = "termuxpp-timer-${name}";
            inherit (config) runtimeInputs;
            text = config.script;
          }
        )
      );
    };

  # Drop unset keys and empty sections so the app's defaults apply.
  section = lib.filterAttrs (_: v: v != null && v != [ ]);
  render =
    t:
    lib.filterAttrs (_: s: s != { }) {
      Timer = section {
        Schedule = t.schedule;
        Description = t.description;
        Persistent = t.persistent;
        Exact = t.exact;
      };
      Conditions = t.conditions;
      Exec = section {
        Command = t.command;
        Timeout = t.timeout;
        Overlap = t.overlap;
        WakeLock = t.wakeLock;
        Environment = lib.mapAttrsToList (k: v: "${k}=${v}") t.environment;
      };
    };
in
{
  options.nixpp.timers = mkOption {
    type = types.attrsOf (types.submodule timerModule);
    default = { };
    description = ''
      TermuxPP timers, installed as ~/.config/termuxpp/timers/NAME.timer.
      The app picks up changed files while it runs (`tpp timers reload`
      forces it).
    '';
  };

  config.xdg.configFile = lib.mapAttrs' (
    name: t:
    lib.nameValuePair "termuxpp/timers/${name}.timer" {
      source = ini.generate "${name}.timer" (render t);
    }
  ) (lib.filterAttrs (_: t: t.enable) config.nixpp.timers);
}
