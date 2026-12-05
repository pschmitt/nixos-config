# Claude Code hooks that tell tmux-agentbar (the tmux sidebar, see
# home-manager/cli/tmux) what each agent pane is doing. Shared by the
# claude-code settings (./tmux-agentbar.nix) and the claude-work wrapper,
# whose --settings file carries no other hooks.
{ lib, pkgs }:
lib.genAttrs
  [
    "SessionStart"
    "UserPromptSubmit"
    "PostToolUse"
    "Notification"
    "Stop"
    "SessionEnd"
  ]
  (_: [
    {
      hooks = [
        {
          type = "command";
          command = "${lib.getExe pkgs.tmux-agentbar} hook";
        }
      ];
    }
  ])
