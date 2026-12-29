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
# with the weekly pace (services.tmux-harness.agents.<id>.usage.pace; the entity
# ids name the accounts, so they are set in nixos-config-private) and the weekly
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
  harness = config.services.tmux-harness;
  look =
    order: a:
    lib.nameValuePair a.id {
      inherit order;
      inherit (a) label icon processes;
      kind = a.kind or null;
      paneAgent = a.agent or null;
      command = a.command or null;
      color = if a ? color then "#${a.color}" else null;
      configDir = sessionDirs.${a.id}.configDir or null;
      # Beside the pace, the sensor of the `ai` launcher's harness of the same id
      usage.weekly.homeassistant =
        if harness.agents.${a.id}.usage.pace.homeassistant != null then
          launcher.harnesses.${a.id}.sensors.week or null
        else
          null;
    };
in
{
  imports = [ inputs.tmux-harness.homeManagerModules.default ];

  options.programs.tmux-harness.hosts = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [
      "fnuc"
      "rofl-wiit-01"
      "gk4"
      "ge2"
    ];
    description = "Hosts running tmux-harnessd, reachable by these ssh names; the web UI shows them too (../../services/tmux-harness-web.nix).";
  };

  config = {
    services.tmux-harness = {
      # Also installs tmux-harness: `hook` for the agents, `pick` for PREFIX-b
      # (../cli/tmux), and `resume`
      enable = true;
      package = pkgs.tmux-harness;
      # The runtime directory, as in ../cli/tmux
      tmuxTmpdir = null;
      # It asks `claude` for its models, which depend on the account
      environment.CLAUDE_CONFIG_DIR = "${config.xdg.configHome}/claude";

      agents = lib.listToAttrs (lib.imap1 look agents);
      # The same secrets the `ai` launcher reads; read by the daemon only when
      # it asks Home Assistant, never logged.
      homeAssistant = {
        urlFile = launcher.homeAssistant.serverFile;
        tokenFile = launcher.homeAssistant.tokenFile;
      };

      settings = {
        # Enter on another host's session focuses the kitty window attached to
        # that host's tmux (tagged by the hooks of kittyFocus below;
        # only when the picker itself runs in kitty; `w` opens a local window).
        pick.enter = "kitty";
        hosts = map (name: { inherit name; }) cfg.hosts;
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
          appServer = true;
        };
        # Read by ../cli/tmux/config/tmux.conf
        tmux = {
          pickKey = "b";
          kittyFocus = true;
          configFile = "tmux/tmux-harness.conf";
        };
      };
    };
  };
}
