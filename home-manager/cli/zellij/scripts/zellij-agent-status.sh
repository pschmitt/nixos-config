# Claude Code/Codex hook: report the agent's state to Zellij with OSC 7501
# (program status), so the pane frame and the tab show working, done, needs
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

app="${ZELLIJ_AGENT_APP:-$(field agent_name)}"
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

# Pane frames are off, so the tab name carries the state too, as a glyph in
# front of the name the shell gave it ("ICON COMMAND"). Only on a change:
# tool calls repeat "working" all the time.
state="${body%%:*}"
state="${state#state=}"
state_file="$state_dir/${ZELLIJ_SESSION_NAME:-default}-${ZELLIJ_PANE_ID:-0}.state"
mkdir -p "$state_dir"
if [[ "$(cat "$state_file" 2>/dev/null)" == "$state" ]]
then
  exit 0
fi
printf '%s\n' "$state" > "$state_file"
[[ "$state" == "clear" ]] && rm -f "$state_file"

# Nerd Font glyphs: hourglass, bell, check, cross
glyph_working=$'\U000F051F'
glyph_blocked=$'\uF0F3'
glyph_done=$'\uF00C'
glyph_error=$'\uF00D'
case "$state" in
  working) glyph=$glyph_working ;;
  blocked) glyph=$glyph_blocked ;;
  done) glyph=$glyph_done ;;
  error) glyph=$glyph_error ;;
  *) glyph="" ;;
esac

[[ -n "${ZELLIJ_PANE_ID:-}" ]] || exit 0
tab=$(zellij action list-panes -t -j 2>/dev/null | jq -c --argjson id "$ZELLIJ_PANE_ID" \
  'first(.[] | select(.is_plugin == false and .id == $id) | {id: .tab_id, name: .tab_name}) // empty')
[[ -n "$tab" ]] || exit 0
tab_id=$(jq -r .id <<< "$tab")
name=$(jq -r .name <<< "$tab")
for old in "$glyph_working" "$glyph_blocked" "$glyph_done" "$glyph_error"
do
  name="${name#"$old "}"
done
zellij action rename-tab -t "$tab_id" "${glyph:+$glyph }$name" >/dev/null 2>&1 || true
