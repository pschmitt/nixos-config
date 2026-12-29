# Claude Code hooks that tell Zellij (home-manager/cli/zellij) what each agent
# pane is doing; they do nothing outside of it. In tmux, tmux-harnessd does that
# with the hooks of its own module (./tmux-harnessd.nix).
{ lib, pkgs, ... }:
{
  programs.claude-code.settings.hooks =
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
              command = lib.getExe (import ../cli/zellij/agent-status.nix { inherit pkgs; });
            }
          ];
        }
      ]);
}
