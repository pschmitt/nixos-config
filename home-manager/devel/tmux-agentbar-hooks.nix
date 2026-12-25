# Claude Code hooks that tell tmux-harnessd (./tmux-harnessd.nix) and Zellij
# (home-manager/cli/zellij) what each agent pane is doing; each hook does
# nothing outside its multiplexer. The tmux sidebar (tmux-agentbar) shows the
# states tmux-harnessd writes (@harness_state). Merged into
# the claude-code settings by ./tmux-agentbar.nix; the claude-work wrapper
# inherits those settings' hooks.
#
# PermissionRequest holds the approval open for tmux-harnessd, so the phone can
# answer it; without an answer the hook exits silently after 540 s and the TUI
# dialog decides. Elicitation (a form of an MCP server) works the same way while
# nobody looks at the pane. PreToolUse and the failure events only feed tmux-harnessd:
# they withdraw a request that was answered in the TUI. PreCompact and
# PostCompact tell it when a compaction starts and ends; the others give it
# denials, interrupts, MCP questions and model switches without reading the
# screen.
#
# --allow-bash-in-bypass: bypass mode still asks before Bash that Claude cannot
# parse (zsh's `${(f)x}`) or an rm it cannot analyze (`rm -f x/*`); the hook
# says yes, except to an rm that names an obvious wipe (/, ~).
{ lib, pkgs }:
let
  harness = "${lib.getExe' pkgs.tmux-harness "tmux-harness"} hook";
  harnessOnly = {
    type = "command";
    command = harness;
  };
  shared = [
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
// lib.genAttrs [
  "PreToolUse"
  "PostToolUseFailure"
  "StopFailure"
  "PreCompact"
  "PostCompact"
  "PermissionDenied"
  "Interrupt"
  "ElicitationResult"
  "PostModelSwitch"
] (_: [ { hooks = [ harnessOnly ]; } ])
// lib.genAttrs [ "PermissionRequest" "Elicitation" ] (event: [
  {
    matcher = "*";
    hooks = [
      {
        type = "command";
        command =
          "${harness} --wait" + lib.optionalString (event == "PermissionRequest") " --allow-bash-in-bypass";
        timeout = 600;
      }
    ];
  }
])
