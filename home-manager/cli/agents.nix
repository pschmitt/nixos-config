# The coding agents, in one place: how to recognize them in a tmux pane, how
# to start them, and how they look. Generated from this list:
# - the agent icons of the tmux and zellij status lines (./tmux/window-icons.nix),
# - the tmux-harness configuration (../devel/tmux-harnessd.nix),
# - the agents' looks in rworker and browser-daemon (./agent-looks.nix),
# - the TermuxPP Chat View's new-conversation agents (../termuxpp).
#
# Fields:
#   id         name of the agent or variant
#   kind       the agent family tmux-harness parses (claude, codex, agy,
#              opencode); unset for agents it does not follow
#   label      display name
#   processes  pane_current_command values that run it
#   agent      for variants sharing a process: the pane's @agent, which the
#              wrapper sets (claude-work, claude-auto)
#   command    what a new session runs; unset: not offered for new sessions
#   icon       Nerd Fonts glyph (codicons 3.5+: cod-claude, cod-openai, ...)
#   color      hex without "#"; matches the resume picker's provider badges
#              (tmux-harness crates/resume/src/ui.rs)
#
# Order matters: the first match wins, so variants come before their base.
[
  {
    id = "claude-work";
    kind = "claude";
    label = "Claude Work";
    processes = [ "claude" ];
    agent = "claude-work";
    command = "claude-work";
    icon = "";
    color = "af87ff";
  }
  {
    id = "claude-auto";
    kind = "claude";
    label = "Claude Auto";
    processes = [ "claude" ];
    agent = "claude-auto";
    command = "claude-auto";
    icon = "";
    color = "005faf";
  }
  {
    id = "claude";
    kind = "claude";
    label = "Claude";
    processes = [ "claude" ];
    command = "claude";
    icon = "";
    color = "d97757";
  }
  {
    id = "codex";
    kind = "codex";
    label = "Codex";
    processes = [ "codex" ];
    command = "codex";
    icon = "";
    color = "48cdb9";
  }
  {
    id = "copilot";
    label = "Copilot";
    processes = [ "copilot" ];
    icon = "";
  }
  {
    id = "agy";
    kind = "agy";
    label = "Antigravity";
    processes = [ "agy" ];
    command = "agy";
    icon = "󰊭";
    color = "8bb5ff";
  }
  {
    id = "opencode";
    kind = "opencode";
    label = "OpenCode";
    processes = [ "opencode" ];
    command = "opencode";
    icon = "󰚩";
    color = "e2e8f0";
  }
  {
    id = "other";
    label = "Other agent";
    processes = [
      "mimo"
      "aider"
      "gemini"
    ];
    icon = "󰚩";
  }
]
