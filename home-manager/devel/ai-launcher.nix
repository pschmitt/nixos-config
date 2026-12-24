# `ai`: start whichever agent harness has the most quota left, going by the
# usage sensors in Home Assistant (Claude Usage, Codex Usage and the
# Google Antigravity). Harnesses that are not installed on a host are skipped.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.ai-launcher;

  harnessModule =
    { name, ... }:
    {
      options = {
        command = lib.mkOption {
          type = lib.types.nonEmptyListOf lib.types.str;
          default = [ name ];
          description = "Command (and leading arguments) that starts the harness.";
        };
        sensors = lib.mkOption {
          # A plain list is still accepted; its entries are labelled by
          # position (session, week).
          type = lib.types.coercedTo (lib.types.listOf lib.types.str) (
            l:
            lib.listToAttrs (
              lib.imap0 (
                i: entity:
                lib.nameValuePair (if i < 2 then lib.elemAt [ "session" "week" ] i else "quota${toString i}") entity
              ) l
            )
          ) (lib.types.attrsOf lib.types.str);
          default = { };
          example = {
            session = "sensor.codex_usage_codex_5h_used";
            week = "sensor.codex_usage_codex_weekly_used";
          };
          description = ''
            Home Assistant entities holding the harness's usage in percent,
            by label (shown next to its bar). The highest one is the
            harness's score.
          '';
        };
        fixedScore = lib.mkOption {
          type = lib.types.nullOr lib.types.number;
          default = null;
          description = ''
            Score for a harness without sensors (lower wins). Null ranks it
            behind every harness whose usage is known.
          '';
        };
        order = lib.mkOption {
          type = lib.types.int;
          default = 50;
          description = "Tie-breaker between equal scores (lower wins).";
        };
      };
    };

  configFile = (pkgs.formats.json { }).generate "ai-launcher.json" {
    inherit (cfg) default;
    homeAssistant = { inherit (cfg.homeAssistant) serverFile tokenFile; };
    harnesses = lib.sort (a: b: a.order < b.order) (
      lib.mapAttrsToList (name: h: {
        inherit name;
        inherit (h)
          command
          sensors
          fixedScore
          order
          ;
      }) cfg.harnesses
    );
  };

  completion = pkgs.writeTextDir "share/zsh/site-functions/_ai" ''
    #compdef ai
    local -a harnesses=(${lib.escapeShellArgs (lib.attrNames cfg.harnesses)})
    _arguments -S \
      '(- *)'{-h,--help}'[show help]' \
      '(-s --status)'{-s,--status}'[show every harness'"'"'s usage]' \
      '(-n --dry-run)'{-n,--dry-run}'[print the command that would run]' \
      '(-u --use)'{-u+,--use=}'[start this harness regardless of usage]:harness:compadd -a harnesses' \
      '*:: :_files'
  '';

  package = pkgs.writeShellApplication {
    name = "ai";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
      pkgs.util-linux
    ];
    text = ''
      export AI_LAUNCHER_CONFIG="''${AI_LAUNCHER_CONFIG:-${configFile}}"
      ${builtins.readFile ./scripts/ai-launcher.sh}
    '';
  };

  secretPath =
    name:
    config.sops.secrets."home-assistant/${name}".path
      or "${config.xdg.configHome}/sops-nix/secrets/home-assistant/${name}";
in
{
  options.programs.ai-launcher = {
    enable = lib.mkEnableOption "the usage-aware `ai` agent launcher" // {
      default = true;
    };

    harnesses = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule harnessModule);
      default = { };
      description = "Agent harnesses `ai` chooses from.";
    };

    default = lib.mkOption {
      type = lib.types.str;
      default = "claude";
      description = "Harness to start when Home Assistant cannot be reached.";
    };

    homeAssistant = {
      serverFile = lib.mkOption {
        type = lib.types.str;
        default = secretPath "server";
        description = "File holding the Home Assistant base URL.";
      };
      tokenFile = lib.mkOption {
        type = lib.types.str;
        default = secretPath "token";
        description = "File holding a Home Assistant long-lived access token.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    programs.ai-launcher.harnesses = {
      claude.order = 10;
      claude-work.order = 20;
      codex.order = 30;
      agy.order = 40;
      # Unmetered: it routes through the subscription pool, so it is the
      # overflow once every metered harness is nearly exhausted.
      opencode = {
        order = 50;
        fixedScore = lib.mkDefault 90;
      };
    };

    home.packages = [
      package
      completion
    ];
  };
}
