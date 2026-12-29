#!/usr/bin/env bash
# Agent hook (Claude Code, Codex, Gemini CLI, Antigravity, OpenCode via its
# plugin) that keeps the agent's tmux window named after its work.
#
# - A window still on automatic-rename (showing "claude", "codex", ...) is
#   renamed to the project directory as a placeholder, and the placeholder is
#   remembered in the window option @agent_window_placeholder. tmux turns
#   automatic-rename off on rename, so names set by the user or an earlier agent
#   are never touched.
# - On a prompt event, while the window still carries that placeholder, the
#   agent is told to pick a name for the task. Once it renamed the window (or
#   cleared the marker because the placeholder already fits) it hears nothing.
#   Where `tmux-harness topic` exists, it is asked for a topic in plain words as
#   well, which tmux-harness shows as the title of the conversation.
#
# - With --session-title (Claude Code) a prompt event also titles the session
#   with that topic, or with the window name when there is none. Claude Code
#   titles a session once, from its first prompt, and its notifications show
#   that title for good; topic and window name follow the work. A title the user
#   set (/rename, --name) is left alone.
#
# Reads the hook JSON (hook_event_name, cwd) on stdin and prints the
# hookSpecificOutput JSON Claude Code and Codex accept, or nothing.

# The placeholder name of a window: the project directory's
project_slug() {
  local name="$1"
  name="${name%/}"
  name="${name##*/}"
  name="${name%.git}"
  name="${name//[[:space:]]/-}"
  printf '%s' "${name:0:20}"
}

placeholder_rename() {
  local cwd="$1"

  local auto
  auto=$(tmux display-message -p -t "$TMUX_PANE" '#{automatic-rename}' 2>/dev/null || true)
  [[ "$auto" == 1 ]] || return 0

  local name
  name=$(project_slug "${cwd:-$PWD}")
  [[ -n "$name" ]] || return 0

  tmux rename-window -t "$TMUX_PANE" "$name" && \
    tmux set-option -w -t "$TMUX_PANE" @agent_window_placeholder "$name"
}

# Runs `tmux-harness topic`; fails quietly where it is missing or too old
harness_topic() {
  command -v tmux-harness >/dev/null || return 1
  timeout 1 tmux-harness topic "$@" 2>/dev/null
}

# Prints the title the session should get, or nothing when it is to stay as it
# is. The title last set here is kept per session, which tells it from one the
# user set and survives a resume in another pane.
next_session_title() {
  local session_id="$1" current_title="$2" window="$3" cwd="$4"

  [[ "$session_id" =~ ^[A-Za-z0-9-]+$ && -n "$window" ]] || return 0

  local title
  title=$(harness_topic --pane "$TMUX_PANE" || true)
  if [[ -z "$title" ]]
  then
    # The project's name says less than the title Claude Code made up
    [[ "$window" != "$(project_slug "$cwd")" ]] || return 0
    title="$window"
  fi
  [[ "$title" != "$current_title" ]] || return 0

  local dir="${XDG_STATE_HOME:-${HOME}/.local/state}/agent-tmux-context/titles"
  local ours=""
  if [[ -r "${dir}/${session_id}" ]]
  then
    ours=$(< "${dir}/${session_id}")
  fi
  [[ -z "$current_title" || "$current_title" == "$ours" ]] || return 0

  mkdir -p "$dir" || return 0
  printf '%s\n' "$title" > "${dir}/${session_id}" || return 0
  find "$dir" -type f -mtime +90 -delete 2>/dev/null || true
  printf '%s' "$title"
}

main() {
  local session_titles=""
  if [[ "${1:-}" == "--session-title" ]]
  then
    session_titles=1
  fi

  local input event_name agy_event cwd is_agy=""
  input=$(cat)
  agy_event=$(jq -r '.hookEventName // empty' <<< "$input" 2>/dev/null || true)
  if [[ -n "$agy_event" ]]
  then
    event_name="$agy_event"
    is_agy=1
  else
    event_name=$(jq -r '.hook_event_name // empty' <<< "$input" 2>/dev/null || true)
  fi
  cwd=$(jq -r '.cwd // empty' <<< "$input" 2>/dev/null || true)

  if [[ -z "$event_name" ]]
  then
    printf 'Missing hook_event_name in hook input\n' >&2
    return 1
  fi

  if [[ -z "${TMUX_PANE:-}" ]] || ! tmux display-message -p -t "$TMUX_PANE" '#{pane_id}' >/dev/null 2>&1
  then
    [[ -n "$is_agy" ]] && printf '{}\n'
    return 0
  fi

  placeholder_rename "$cwd"

  # Prompt events: UserPromptSubmit (Claude Code, Codex, OpenCode plugin),
  # BeforeAgent (Gemini CLI), PreInvocation with invocationNum == 0 (Antigravity)
  case "$event_name" in
    UserPromptSubmit|BeforeAgent)
      ;;
    PreInvocation)
      local invocation_num
      invocation_num=$(jq -r '.invocationNum // 0' <<< "$input" 2>/dev/null || true)
      if [[ "$invocation_num" != "0" ]]
      then
        printf '{}\n'
        return 0
      fi
      ;;
    *)
      [[ -n "$is_agy" ]] && printf '{}\n'
      return 0
      ;;
  esac

  local current placeholder
  current=$(tmux display-message -p -t "$TMUX_PANE" '#{window_name}' 2>/dev/null || true)
  placeholder=$(tmux show-options -wqv -t "$TMUX_PANE" @agent_window_placeholder 2>/dev/null || true)
  if [[ -z "$placeholder" || "$current" != "$placeholder" ]]
  then
    if [[ -z "$session_titles" ]]
    then
      [[ -n "$is_agy" ]] && printf '{}\n'
      return 0
    fi
    local title
    title=$(next_session_title \
      "$(jq -r '.session_id // empty' <<< "$input")" \
      "$(jq -r '.session_title // empty' <<< "$input")" \
      "$current" "${cwd:-$PWD}")
    [[ -n "$title" ]] || return 0
    jq -cn \
      --arg event_name "$event_name" \
      --arg title "$title" \
      '{hookSpecificOutput: {hookEventName: $event_name, sessionTitle: $title}}'
    return 0
  fi

  local context
  context="This agent runs in tmux pane ${TMUX_PANE}, whose window still has the placeholder name '${current}'. As soon as the user's request is clear, name the window after the task (max 20 chars, lowercase, '-' separated): tmux rename-window -t '${TMUX_PANE}' 'short-task-name'. If '${current}' already describes the task, keep it and run: tmux set-option -wu -t '${TMUX_PANE}' @agent_window_placeholder. Always pass this explicit pane target; never rename the active window."
  if harness_topic --help >/dev/null
  then
    context+=" In the same step say what the conversation is about, for people to read (sentence case, 3 to 7 words, no slug): tmux-harness topic --pane '${TMUX_PANE}' 'Tailscale fallback for the web UI'. Set both again whenever the topic changes."
  fi

  if [[ -n "$is_agy" ]]
  then
    jq -cn \
      --arg context "$context" \
      '{injectSteps: [{systemMessage: {systemMessage: $context}}]}'
  else
    jq -cn \
      --arg event_name "$event_name" \
      --arg context "$context" \
      '{hookSpecificOutput: {hookEventName: $event_name, additionalContext: $context}}'
  fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
