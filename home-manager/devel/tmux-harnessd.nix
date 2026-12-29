# tmux-harnessd: the agent daemon of the default tmux server. Serves the
# TermuxPP Chat View on a Unix socket only
# ($XDG_RUNTIME_DIR/tmux-harness/default.sock); the phone forwards it over SSH
# (home-manager/termuxpp). The service and what connects the agents to it are
# tmux-harness's own module (its docs/nix.md); here is what is ours.
#
# ~/.config/tmux-harness/config.toml lists the agents from ../cli/agents.nix:
# how the daemon tells variants apart (claude-work, claude-auto) and how they
# look, for the Chat View and `tmux-harness pick`, and the hosts whose agents
# `tmux-harness pick` also lists (over ssh; the local host is skipped), with
# kitty focusing for them (tmux-harness docs/pick.md).
#
# Usage pace in the Chat View header: per agent, a Home Assistant sensor
# with the weekly pace (programs.tmux-harness.usage.<id>.pace; the entity ids
# name the accounts, so they are set in nixos-config-private) and the weekly
# usage sensor the `ai` launcher already reads (./ai-launcher.nix). The
# daemon asks Home Assistant only while an app watches (tmux-harness
# docs/design.md, "Usage pace").
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.tmux-harness;
  launcher = config.programs.ai-launcher;
  sessionDirs = config.programs.resume.agents;
  agents = import ../cli/agents.nix;
  # [agents.usage] of an agent: its pace sensor, plus the weekly usage
  # sensor of the `ai` launcher's harness of the same id.
  usageOf =
    id:
    let
      week = launcher.harnesses.${id}.sensors.week or null;
      pace = cfg.usage.${id}.pace or null;
    in
    lib.optionalAttrs (pace != null) {
      usage = {
        pace.homeassistant = pace;
      }
      // lib.optionalAttrs (week != null) { weekly.homeassistant = week; };
    };
  agentConfig =
    a:
    {
      inherit (a)
        id
        label
        icon
        processes
        ;
    }
    // lib.optionalAttrs (a ? kind) { inherit (a) kind; }
    // lib.optionalAttrs (a ? agent) { pane-agent = a.agent; }
    // lib.optionalAttrs (a ? command) { inherit (a) command; }
    // lib.optionalAttrs (sessionDirs ? ${a.id}) { config-dir = sessionDirs.${a.id}.configDir; }
    // lib.optionalAttrs (a ? color) { color = "#${a.color}"; }
    // lib.optionalAttrs (cfg.models ? ${a.id}) { models = cfg.models.${a.id}; }
    // usageOf a.id;
in
{
  imports = [ inputs.tmux-harness.homeManagerModules.default ];

  options.programs.tmux-harness = {
    hosts = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "fnuc"
        "rofl-wiit-01"
        "gk4"
        "ge2"
      ];
      description = "Hosts running tmux-harnessd, reachable by these ssh names; the web UI shows them too (../../services/tmux-harness-web.nix).";
    };

    models = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.listOf (
          lib.types.submodule {
            options = {
              id = lib.mkOption {
                type = lib.types.str;
                description = "What the agent's --model takes.";
              };
              label = lib.mkOption {
                type = lib.types.str;
                description = "Shown in the Chat View.";
              };
            };
          }
        )
      );
      default = { };
      description = "Models per agent id for wrappers that do not run their kind's usual ones (claude-auto).";
    };

    usage = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options.pace = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            example = "sensor.claude_usage_example_week_usage_pace";
            description = "Home Assistant entity with the agent's weekly usage pace in percentage points.";
          };
        }
      );
      default = { };
      description = "Usage sources per agent id (claude, claude-work, codex, agy) for the Chat View's pace chip.";
    };
  };

  config = {
    # The module's hooks start with the first prompt: this one tells of an agy
    # that was only opened
    programs.antigravity-cli.hooks.tmux-harness-start.SessionStart = [
      {
        type = "command";
        command = "${lib.getExe' config.services.tmux-harness.package "tmux-harness"} hook";
      }
    ];

    services.tmux-harness = {
      # Also installs tmux-harness: `hook` for the agents, `pick` for PREFIX-b
      # (../cli/tmux), and `resume`
      enable = true;
      package = pkgs.tmux-harness;
      # The runtime directory, as in ../cli/tmux
      tmuxTmpdir = null;
      # It asks `claude` for its models, which depend on the account
      environment.CLAUDE_CONFIG_DIR = "${config.xdg.configHome}/claude";

      settings = {
        agents = map agentConfig agents;
        # Enter on another host's session focuses the kitty window attached to
        # that host's tmux (tagged by the hooks in ../cli/tmux/config/keys.conf;
        # only when the picker itself runs in kitty; `w` opens a local window).
        pick.enter = "kitty";
        hosts = map (name: { inherit name; }) cfg.hosts;
        # The same secrets the `ai` launcher reads; read by the daemon only when
        # it asks Home Assistant, never logged.
        homeassistant = {
          url-file = launcher.homeAssistant.serverFile;
          token-file = launcher.homeAssistant.tokenFile;
        };
      };

      # Claude's and agy's hooks, Claude's status line and agy's wrapper are the
      # module's. claude-work takes over the hooks and the status line (../work/ai.nix).
      integrations = {
        # Bypass mode still asks before Bash that Claude cannot parse (zsh's
        # `${(f)x}`) or an rm it cannot analyze (`rm -f x/*`); the hook says yes,
        # except to an rm that names an obvious wipe (/, ~).
        claude.allowBashInBypass = true;
        codex = {
          # In /etc/codex/requirements.toml (modules/codex-managed-hooks.nix)
          hooks = false;
          # ./ai/codex.nix
          appServer = false;
        };
      };
    };
  };
}
