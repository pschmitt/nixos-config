# `zellij-agent-status`: the agent hook that reports Claude Code's state to
# Zellij (scripts/zellij-agent-status.sh). Shared by this module and the
# agent hook lists in home-manager/devel/tmux-agentbar-hooks.nix.
{ pkgs }:
pkgs.writeShellApplication {
  name = "zellij-agent-status";
  runtimeInputs = with pkgs; [
    coreutils
    gawk
    jq
    zellij
  ];
  text = builtins.readFile ./scripts/zellij-agent-status.sh;
}
