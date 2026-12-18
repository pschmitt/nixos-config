# Claude Code hooks that tell tmux-agentbar (the tmux sidebar, see
# home-manager/cli/tmux), tmux-harnessd (./tmux-harnessd.nix) and Zellij
# (home-manager/cli/zellij) what each agent pane is doing; each hook does
# nothing outside its multiplexer. Merged into
# the claude-code settings by ./tmux-agentbar.nix; the claude-work wrapper
# inherits those settings' hooks.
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
        {
          type = "command";
          command = "${lib.getExe' pkgs.tmux-harness "tmux-harness"} hook";
        }
        {
          type = "command";
          command = lib.getExe (import ../cli/zellij/agent-status.nix { inherit pkgs; });
        }
      ];
    }
  ])
