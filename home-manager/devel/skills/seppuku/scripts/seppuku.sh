#!/usr/bin/env bash

# Close the tmux pane of the agent that runs this script, or its window when no
# other agent is in there. The closing happens in the background, after the
# agent's turn has ended, so that its last reply is still delivered.

# Seconds before the first look, and how long to wait for the turn to end
DELAY=5
MAX_WAIT=300

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Close this agent's own tmux pane once its turn is over. The whole window closes
when its other panes are only this agent's panels or idle shells.

Options:
  --pane         Close only the pane (and this agent's panels)
  --window       Close the window even if other programs run in it.
                 Refuses when another agent is in it
  -n, --dry-run  Only say what would be closed
  --cancel       Call off a scheduled closing
  -h, --help     Show this help
EOF
}

# The state tmux-harnessd reports for each agent: "PANE STATE" lines. Nothing
# when the daemon is not there.
agent_states() {
  tmux-harness sessions --json 2>/dev/null |
    jq -r '.sessions[]? | select(.paneId) | "\(.paneId) \(.state)"' 2>/dev/null
}

pane_field() {
  tmux display-message -p -t "$1" "$2" 2>/dev/null
}

# PIDs of a process and everything below it
process_tree() {
  local pid="$1"
  local child

  printf '%s\n' "$pid"
  while read -r child
  do
    process_tree "$child"
  done < <(ps -o pid= --ppid "$pid" 2>/dev/null)
}

is_below() {
  local ancestor="$1"
  local pid="$2"

  while [[ -n "$pid" && "$pid" -gt 1 ]]
  do
    if [[ "$pid" == "$ancestor" ]]
    then
      return 0
    fi
    pid=$(ps -o ppid= -p "$pid" 2>/dev/null)
    pid="${pid//[[:space:]]/}"
  done
  return 1
}

has_agent() {
  local pane="$1"
  local pid comm

  if grep -q "^${pane} " <<< "$(agent_states)"
  then
    return 0
  fi

  while read -r pid
  do
    comm=$(ps -o comm= -p "$pid" 2>/dev/null)
    comm="${comm#.}"
    case "${comm%-wrapped}" in
      claude|codex|opencode|agy|gemini)
        return 0
        ;;
    esac
  done < <(process_tree "$(pane_field "$pane" '#{pane_pid}')")
  return 1
}

is_idle_shell() {
  local pid comm

  pid=$(pane_field "$1" '#{pane_pid}')
  comm=$(ps -o comm= -p "$pid" 2>/dev/null)
  case "${comm#-}" in
    bash|zsh|sh|fish)
      [[ -z "$(ps -o pid= --ppid "$pid" 2>/dev/null)" ]]
      ;;
    *)
      return 1
      ;;
  esac
}

# Prints "window" or "pane", and the reason on stderr
decide() {
  local own="$1"
  local mode="$2"
  local pane owner busy=""

  if [[ "$mode" == pane ]]
  then
    printf 'pane\n'
    return 0
  fi

  while read -r pane owner
  do
    if [[ "$pane" == "$own" || "$owner" == "$own" ]]
    then
      continue
    fi
    if has_agent "$pane"
    then
      if [[ "$mode" == window ]]
      then
        printf 'Another agent runs in %s of this window: not closing it\n' "$pane" >&2
        return 1
      fi
      printf 'Another agent runs in %s: the window stays\n' "$pane" >&2
      printf 'pane\n'
      return 0
    fi
    if ! is_idle_shell "$pane"
    then
      busy="$pane"
    fi
  done < <(tmux list-panes -t "$own" -F '#{pane_id} #{@follow_owner}')

  if [[ -n "$busy" && "$mode" != window ]]
  then
    printf 'Something runs in %s: the window stays\n' "$busy" >&2
    printf 'pane\n'
    return 0
  fi
  printf 'window\n'
}

close_now() {
  local own="$1"
  local what="$2"
  local pane owner

  if [[ "$what" == window ]]
  then
    tmux kill-window -t "$own"
    return
  fi

  while read -r pane owner
  do
    if [[ "$owner" == "$own" ]]
    then
      tmux kill-pane -t "$pane"
    fi
  done < <(tmux list-panes -a -F '#{pane_id} #{@follow_owner}')
  tmux kill-pane -t "$own"
}

# Runs from the tmux server, outside the pane
fire() {
  local own="$1"
  local pid="$2"
  local mode="$3"
  local token="$4"
  local waited=0
  local what

  while true
  do
    # Called off, or the pane is gone or runs something else by now
    if [[ "$(pane_field "$own" '#{@seppuku} #{pane_pid}')" != "$token $pid" ]]
    then
      return 0
    fi
    if ! grep -qx "$own working" <<< "$(agent_states)"
    then
      break
    fi
    if [[ "$waited" -ge "$MAX_WAIT" ]]
    then
      tmux set-option -p -t "$own" -u @seppuku
      tmux display-message -t "$own" 'seppuku: the agent is still working, not closing'
      return 0
    fi
    sleep 2
    waited=$((waited + 2))
  done

  # Looked at again: another agent may have started in the window meanwhile
  what=$(decide "$own" "$mode" 2>/dev/null) || what=pane
  close_now "$own" "$what"
}

schedule() {
  local own="$1"
  local pid="$2"
  local mode="$3"
  local token="$$-${RANDOM}"
  local self command

  self=$(realpath "${BASH_SOURCE[0]}") || return 1
  printf -v command 'PATH=%q TMUX=%q %q --fire %q %q %q %q >/dev/null 2>&1 || true' \
    "$PATH" "$TMUX" "$self" "$own" "$pid" "$mode" "$token"
  tmux set-option -p -t "$own" @seppuku "$token" || return 1
  # tmux expands formats in the command
  tmux run-shell -b -d "$DELAY" "${command//#/##}"
}

main() {
  local mode=auto
  local dry_run=""
  local cancel=""
  local own="${TMUX_PANE:-}"
  local pid what

  while [[ -n "${1:-}" ]]
  do
    case "$1" in
      -h|--help)
        usage
        return 0
        ;;
      --pane)
        mode=pane
        shift
        ;;
      --window)
        mode=window
        shift
        ;;
      -n|--dry-run)
        dry_run=1
        shift
        ;;
      --cancel)
        cancel=1
        shift
        ;;
      --fire)
        shift
        fire "$@"
        return
        ;;
      *)
        printf 'Unknown argument: %s\n' "$1" >&2
        usage >&2
        return 2
        ;;
    esac
  done

  if [[ -z "${TMUX:-}" || -z "$own" ]]
  then
    printf 'Not in tmux: no pane to close\n' >&2
    return 1
  fi
  pid=$(pane_field "$own" '#{pane_pid}')
  # An inherited TMUX_PANE can name somebody else's pane
  if [[ -z "$pid" ]] || ! is_below "$pid" "$$"
  then
    printf 'This process does not run in %s: not closing it\n' "$own" >&2
    return 1
  fi

  if [[ -n "$cancel" ]]
  then
    tmux set-option -p -t "$own" -u @seppuku || return 1
    printf 'Called off\n'
    return 0
  fi

  what=$(decide "$own" "$mode") || return 1
  if [[ -n "$dry_run" ]]
  then
    printf 'Would close the %s of %s (%s)\n' "$what" "$own" \
      "$(pane_field "$own" '#{session_name}:#{window_index} #{window_name}')"
    return 0
  fi

  schedule "$own" "$pid" "$mode" || return 1
  printf 'The %s of %s closes when this turn is over. End it now.\n' "$what" "$own"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
