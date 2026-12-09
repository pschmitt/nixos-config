{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.mickey;
  toml = pkgs.formats.toml { };
  python = pkgs.python3.withPackages (ps: [ ps.tomlkit ]);
  configFile = "${config.xdg.configHome}/mickey/config.toml";
  executable = lib.getExe cfg.package;
  managedSettings = toml.generate "mickey-managed.toml" (
    cfg.settings
    // lib.optionalAttrs (cfg.peers != { }) {
      peer = lib.mapAttrsToList (
        name: peer:
        {
          inherit name;
          inherit (peer) address;
        }
        // lib.optionalAttrs (peer.position != null) { inherit (peer) position; }
      ) cfg.peers;
    }
  );
  # The user units that talk to Hyprland, for mickey-hyprland-follow.
  hyprlandUnits = [
    "mickey.service"
  ]
  ++ lib.optional cfg.awayCursorIndicator "mickey-cursor.service"
  ++ lib.optional (cfg.handoffAnimation || cfg.awayCursorIndicator) "mickey-handoff.service";
  hyprlandFollow = pkgs.writeShellApplication {
    name = "mickey-hyprland-follow";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnused
      pkgs.systemd
    ];
    text = builtins.readFile ./scripts/mickey-hyprland-follow.sh;
  };
in
{
  options.programs.mickey = {
    enable = lib.mkEnableOption "Mickey keyboard and mouse sharing";
    package = lib.mkPackageOption pkgs "mickey" { };
    handoffAnimation = lib.mkEnableOption "the Wayland overlay for Mickey’s optional edge handoff animations";
    awayCursorIndicator = lib.mkEnableOption "a badge beside the visible cursor while Mickey input is elsewhere";

    settings = lib.mkOption {
      inherit (toml) type;
      default = { };
      description = ''
        Mickey TOML settings applied to its writable configuration when the
        service starts. Declared settings take precedence. Other settings and
        pairing state are preserved. Define peers through
        {option}`programs.mickey.peers`.
      '';
    };

    peers = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            address = lib.mkOption {
              type = lib.types.strMatching "[^[:space:]]+:[0-9]+";
              example = "desktop.example.org:4242";
              description = "Peer hostname or IP address with its TCP port.";
            };

            position = lib.mkOption {
              type = lib.types.nullOr (
                lib.types.addCheck (lib.types.listOf lib.types.int) (coordinates: builtins.length coordinates == 2)
              );
              default = null;
              example = [
                1920
                120
              ];
              description = ''
                Peer desktop origin as two integers in logical pixels. Null
                leaves its position under Mickey's control.
              '';
            };
          };
        }
      );
      default = { };
      description = ''
        Peers to set up by name. Existing pairing keys and other fields are
        preserved. New peers still need interactive pairing.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !(cfg.settings ? peer);
        message = "Define Mickey peers with programs.mickey.peers.";
      }
    ];

    programs.mickey.settings = {
      updates.check = lib.mkDefault false;
      interface.handoff_animation = lib.mkIf cfg.handoffAnimation (lib.mkDefault true);
    };

    home.packages = [ cfg.package ];

    systemd.user.services = {
      mickey-cursor = lib.mkIf cfg.awayCursorIndicator {
        Unit = {
          Description = "Track Mickey’s away cursor";
          PartOf = [ "graphical-session.target" ];
          After = [ "graphical-session.target" ];
        };

        Service = {
          ExecStart = "${lib.getExe pkgs.python3} ${./scripts/mickey-cursor.py}";
          ExecStopPost = "${lib.getExe pkgs.python3} ${./scripts/mickey-cursor.py} --restore";
          Restart = "on-failure";
        };

        Install.WantedBy = [ "graphical-session.target" ];
      };

      mickey-handoff = lib.mkIf (cfg.handoffAnimation || cfg.awayCursorIndicator) {
        Unit = {
          Description = "Mickey handoff visuals";
          PartOf = [ "graphical-session.target" ];
          After = [ "graphical-session.target" ];
        };

        Service = {
          ExecStart = "${lib.getExe pkgs.quickshell} -p ${./mickey-handoff.qml}";
          # Shown next to the away cursor; Mickey's default is the next-PC hotkey + 0.
          Environment = [
            "MICKEY_HOME_HOTKEY=${
              cfg.settings.hotkeys.home or "${cfg.settings.hotkeys.next or "AltGr+RightShift"}+0"
            }"
          ];
          Restart = "on-failure";
        };

        Install.WantedBy = [ "graphical-session.target" ];
      };

      # A Hyprland that crashed and restarted in the same session gets a new
      # instance signature; the units above keep the old one until restarted.
      mickey-hyprland-follow = {
        Unit.Description = "Restart Mickey units still bound to a previous Hyprland";
        Service = {
          Type = "oneshot";
          ExecStart = "${lib.getExe hyprlandFollow} ${lib.escapeShellArgs hyprlandUnits}";
        };
      };

      mickey = {
        Unit = {
          Description = "Mickey keyboard and mouse sharing";
          PartOf = [ "graphical-session.target" ];
          After = [ "graphical-session.target" ];
        };

        Service = {
          ExecStartPre = "${lib.getExe python} ${./scripts/mickey-config.py} ${lib.escapeShellArg configFile} ${managedSettings}";
          ExecStart = "${executable} run";
          Environment = lib.optional cfg.handoffAnimation "MICKEY_HANDOFF_FILE=%t/mickey-handoff.json";
          Restart = "on-failure";
          RestartSec = 3;
          TimeoutStopSec = 10;
        };

        Install.WantedBy = [ "graphical-session.target" ];
      };
    };

    # A new instance directory appears when Hyprland (re)starts.
    systemd.user.paths.mickey-hyprland-follow = {
      Unit = {
        Description = "Watch for a restarted Hyprland";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
      };
      Path.PathChanged = "%t/hypr";
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
