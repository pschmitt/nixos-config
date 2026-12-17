# Agent states for the tmux sidebar from Claude Code and Antigravity (agy).
# Codex gets the same hooks in modules/codex-managed-hooks.nix.
{ lib, pkgs, ... }:
let
  agentbar = {
    type = "command";
    command = "${lib.getExe pkgs.tmux-agentbar} hook";
  };
in
{
  programs = {
    claude-code.settings.hooks = import ./tmux-agentbar-hooks.nix { inherit lib pkgs; };

    # agy has no prompt or permission events: PreInvocation starts a turn (it
    # carries lastUserInput), Stop ends it. Tool events take a matcher group.
    antigravity-cli.hooks.tmux-agentbar = {
      SessionStart = [ agentbar ];
      PreInvocation = [ agentbar ];
      PostInvocation = [ agentbar ];
      Stop = [ agentbar ];
      PreToolUse = [
        {
          matcher = "";
          hooks = [ agentbar ];
        }
      ];
      PostToolUse = [
        {
          matcher = "";
          hooks = [ agentbar ];
        }
      ];
    };
  };
}
