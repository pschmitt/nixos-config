# Agent states for tmux-harnessd (shown by the tmux sidebar too) from Claude Code and
# Antigravity (agy). Codex gets the same hooks in
# modules/codex-managed-hooks.nix.
{ lib, pkgs, ... }:
let
  harness = {
    type = "command";
    command = "${lib.getExe' pkgs.tmux-harness "tmux-harness"} hook";
  };
in
{
  programs = {
    claude-code.settings.hooks = import ./tmux-agentbar-hooks.nix { inherit lib pkgs; };

    # agy has no prompt or permission events: PreInvocation starts a turn (it
    # carries lastUserInput), Stop ends it. Tool events take a matcher group.
    antigravity-cli.hooks.tmux-agentbar = {
      SessionStart = [
        harness
      ];
      PreInvocation = [
        harness
      ];
      PostInvocation = [
        harness
      ];
      Stop = [
        harness
      ];
      PreToolUse = [
        {
          matcher = "";
          hooks = [
            harness
          ];
        }
      ];
      PostToolUse = [
        {
          matcher = "";
          hooks = [
            harness
          ];
        }
      ];
    };
  };
}
