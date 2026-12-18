# Claude Code hooks that tell tmux-agentbar (the tmux sidebar, see
# home-manager/cli/tmux), tmux-harnessd (./tmux-harnessd.nix) and Zellij
# (home-manager/cli/zellij) what each agent pane is doing; each hook does
# nothing outside its multiplexer. Merged into
# the claude-code settings by ./tmux-agentbar.nix; the claude-work wrapper
# inherits those settings' hooks.
#
# PermissionRequest holds the approval open for tmux-harnessd, so the phone can
# answer it; without an answer the hook exits silently after 540 s and the TUI
# dialog decides. PreToolUse and the failure events only feed tmux-harnessd:
# they withdraw a request that was answered in the TUI.
{ lib, pkgs }:
let
  harness = "${lib.getExe' pkgs.tmux-harness "tmux-harness"} hook";
  harnessOnly = {
    type = "command";
    command = harness;
  };
  shared = [
    {
      type = "command";
      command = "${lib.getExe pkgs.tmux-agentbar} hook";
    }
    harnessOnly
    {
      type = "command";
      command = lib.getExe (import ../cli/zellij/agent-status.nix { inherit pkgs; });
    }
  ];
in
lib.genAttrs [
  "SessionStart"
  "UserPromptSubmit"
  "PostToolUse"
  "Notification"
  "Stop"
  "SessionEnd"
] (_: [ { hooks = shared; } ])
// lib.genAttrs [ "PreToolUse" "PostToolUseFailure" "StopFailure" ] (_: [
  { hooks = [ harnessOnly ]; }
])
// {
  PermissionRequest = [
    {
      matcher = "*";
      hooks = [
        {
          type = "command";
          command = "${harness} --wait";
          timeout = 600;
        }
      ];
    }
  ];
}
