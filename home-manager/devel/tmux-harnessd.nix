# tmux-harnessd: the agent daemon of the default tmux server. Serves the
# TermuxPP Chat View on a Unix socket only
# ($XDG_RUNTIME_DIR/tmux-harness/default.sock); the phone forwards it over SSH
# (home-manager/termuxpp). Agent states come from `tmux-harness hook`
# (./tmux-agentbar.nix, modules/codex-managed-hooks.nix).
#
# ~/.config/tmux-harness/config.toml lists the agents from ../cli/agents.nix:
# how the daemon tells variants apart (claude-work, claude-auto) and how they
# look, for the Chat View and `tmux-harness pick`, and the hosts whose agents
# `tmux-harness pick` also lists (over ssh; the local host is skipped), with
# kitty focusing for them (tmux-harness docs/pick.md).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  agents = import ../cli/agents.nix;
  # Hosts running tmux-harnessd, reachable by these ssh names; aliases are the
  # other names their kitty tabs ssh to (for `enter = "kitty"` below).
  harnessHosts = [
    { name = "fnuc"; }
    {
      name = "rofl-wiit-01";
      aliases = [ "rw1" ];
    }
    { name = "gk4"; }
    { name = "ge2"; }
  ];
  toml = pkgs.formats.toml { };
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
    // lib.optionalAttrs (a ? color) { color = "#${a.color}"; };
in
{
  # tmux-harness: `hook` for the agents, `pick` for PREFIX-b (../cli/tmux).
  home.packages = [ pkgs.tmux-harness ];

  xdg.configFile."tmux-harness/config.toml".source = toml.generate "tmux-harness-config.toml" {
    agents = map agentConfig agents;
    # Enter on another host's session focuses the kitty tab that is ssh'd to
    # it (only when the picker itself runs in kitty; `w` opens a local
    # window instead).
    pick.enter = "kitty";
    hosts = harnessHosts;
  };

  systemd.user.services.tmux-harnessd = {
    Unit = {
      Description = "tmux-harness agent daemon";
      After = [ "network.target" ];
    };
    Service = {
      Environment = [
        "TMUX_TMPDIR=%t"
        "PATH=${config.home.profileDirectory}/bin:/run/current-system/sw/bin"
      ];
      ExecStart = lib.getExe' pkgs.tmux-harness "tmux-harnessd";
      Restart = "on-failure";
      RestartSec = "5s";
    };
    Install.WantedBy = [ "default.target" ];
  };
}
