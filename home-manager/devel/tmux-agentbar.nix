# Agent states for the tmux sidebar from Claude Code. Codex gets the same
# hooks in modules/codex-managed-hooks.nix.
{ lib, pkgs, ... }:
{
  programs.claude-code.settings.hooks = import ./tmux-agentbar-hooks.nix { inherit lib pkgs; };
}
