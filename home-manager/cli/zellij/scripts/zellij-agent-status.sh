# Claude Code/Codex hook: report the agent's state to Zellij with OSC 7501
# (program status), so zellij-agentbar shows working, done, needs
# you or error. The zellij counterpart of `tmux-agentbar hook`; does
# nothing outside Zellij. Reads the hook JSON on stdin.

[[ -n "${ZELLIJ:-}" ]] || exit 0

event=$(cat)
field() {
  jq -r --arg k "$1" '.[$k] // empty' <<< "$event"
}

# The hook's stdio are pipes: write to the terminal of the nearest ancestor
# (the agent) that has one
pane_tty() {
  local pid=$PPID tty
  for _ in 1 2 3 4 5 6
  do
    tty=$(readlink "/proc/$pid/fd/1" 2>/dev/null) || return 1
    if [[ "$tty" == /dev/pts/* ]]
    then
      printf '%s\n' "$tty"
      return 0
    fi
    pid=$(awk '{ print $4 }' "/proc/$pid/stat" 2>/dev/null) || return 1
    [[ "$pid" -gt 1 ]] || return 1
  done
  return 1
}

b64() {
  printf '%s' "$1" | base64 -w0
}

# The prompt of the current turn, kept per pane: each status replaces the
# previous one, and tool calls should not drop it
state_dir="${XDG_RUNTIME_DIR:-/tmp}/zellij-agent-status"
prompt_file="$state_dir/${ZELLIJ_SESSION_NAME:-default}-${ZELLIJ_PANE_ID:-0}"

# The agent, as the claude wrapper tags tmux panes (@agent): the config
# dir's name (claude-work, claude-auto), so the agentbar picks its icon
app="${ZELLIJ_AGENT_APP:-}"
if [[ -z "$app" && -n "${CLAUDE_CONFIG_DIR:-}" ]]
then
  app="${CLAUDE_CONFIG_DIR%/}"
  app="${app##*/}"
  app="${app#.}"
fi
app="${app:-$(field agent_name)}"
app="${app:-claude}"
body=""
case "$(field hook_event_name)" in
  SessionStart)
    [[ "$(field source)" == "compact" ]] && exit 0
    rm -f "$prompt_file"
    body="state=idle"
    ;;
  UserPromptSubmit)
    mkdir -p "$state_dir"
    # One line, cut by characters: Zellij drops a message that is not UTF-8
    jq -r '.prompt // "" | gsub("\\s+"; " ") | ltrimstr(" ") | rtrimstr(" ") | .[0:300]' \
      <<< "$event" > "$prompt_file"
    body="state=working"
    ;;
  PreToolUse | PostToolUse | PostToolUseFailure)
    body="state=working"
    ;;
  PermissionRequest)
    body="state=blocked:kind=permission"
    ;;
  Notification)
    case "$(field notification_type)" in
      permission_prompt) body="state=blocked:kind=permission" ;;
      elicitation_dialog) body="state=blocked:kind=question" ;;
      *) exit 0 ;;
    esac
    ;;
  Stop)
    body="state=done"
    ;;
  StopFailure)
    body="state=error"
    ;;
  SessionEnd)
    rm -f "$prompt_file"
    body="state=clear"
    ;;
  *)
    exit 0
    ;;
esac

if [[ "$body" != "state=clear" ]]
then
  body+=":app=${app//[^A-Za-z0-9_.+-]/}"
  if [[ -s "$prompt_file" ]]
  then
    body+=":msg=$(b64 "$(< "$prompt_file")")"
  fi
fi

if tty=$(pane_tty)
then
  printf '\033]7501;%s\007' "$body" > "$tty" 2>/dev/null || true
fi
