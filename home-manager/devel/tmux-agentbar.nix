# Claude Code hooks that tell tmux-agentbar (the tmux sidebar, see
# home-manager/cli/tmux) what each agent pane is doing. Codex gets the same
# hooks in modules/codex-managed-hooks.nix.
{ lib, pkgs, ... }:
let
  hook = [
    {
      hooks = [
        {
          type = "command";
          command = "${lib.getExe pkgs.tmux-agentbar} hook";
        }
      ];
    }
  ];
in
{
  programs.claude-code.settings.hooks = lib.genAttrs [
    "SessionStart"
    "UserPromptSubmit"
    "PostToolUse"
    "Notification"
    "Stop"
    "SessionEnd"
  ] (_: hook);
}
