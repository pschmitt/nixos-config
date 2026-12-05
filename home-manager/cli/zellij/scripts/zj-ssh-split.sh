# tmux-ssh-split for zellij: split the pane (or open a tab) and, when the
# pane runs ssh, connect the new one to the same host, without the remote
# command and in the remote cwd (from OSC 7). Runs as a short-lived floating
# pane (see config.kdl) and splits the pane the keybinding came from. Argument parsing comes from tmux-ssh-split itself
# ($TMUX_SSH_SPLIT_LIB).

# shellcheck disable=SC1090
source "${TMUX_SSH_SPLIT_LIB:?}"

# Programs that may run ssh themselves: a pane running one of them splits
# into a plain shell (tmux: @ssh-split-ignore-programs)
IGNORE_PROGRAMS=(claude claude-work codex agy gemini opencode copilot)

mode="${1:-right}"
case "$mode" in
  right | down | tab) ;;
  *)
    echo "Usage: ${0##*/} right|down|tab" >&2
    exit 2
    ;;
esac

session="${ZELLIJ_SESSION_NAME:?not inside zellij}"
self="${ZELLIJ_PANE_ID:?not inside zellij}"

panes=$(zellij action list-panes -a -j)
# Zellij names the pane a keybinding's Run came from; without it (run from
# the CLI), the tiled pane that keeps the focus under this floating one
origin_id="${ZELLIJ_ORIGIN_PANE_ID:-}"
origin_id="${origin_id#terminal_}"
if [[ -z "$origin_id" ]]
then
  tab_id=$(jq -r --argjson id "$self" \
    'first(.[] | select(.is_plugin == false and .id == $id) | .tab_id) // empty' <<< "$panes")
  origin_id=$(jq -r --argjson id "$self" --argjson tab "${tab_id:-0}" \
    'first(.[] | select(.is_plugin == false and .tab_id == $tab and .id != $id
      and .is_floating == false and .is_focused) | .id) // empty' <<< "$panes")
fi
origin=$(jq -c --argjson id "${origin_id:-null}" \
  'first(.[] | select(.is_plugin == false and .id == $id)) // empty' <<< "$panes")
if [[ -z "$origin" ]]
then
  echo "No pane to split" >&2
  sleep 2
  exit 1
fi

# Zellij knows the pane's foreground command ("ssh -p 2222 host") and its
# cwd, local or reported by a remote shell with OSC 7 (is_local is tested
# explicitly: the jq alternative operator // would replace false too)
IFS=$'\t' read -r command is_local reported_cwd pane_cwd < <(jq -r '[
    .pane_command // "",
    (if .command_state.cwd == null then "true" else (.command_state.cwd.is_local | tostring) end),
    .command_state.cwd.path // "",
    .pane_cwd // ""
  ] | @tsv' <<< "$origin")
read -r program _ <<< "$command"
program="${program##*/}"

ignored=""
for ignore in "${IGNORE_PROGRAMS[@]}"
do
  [[ "$program" != "$ignore" ]] || ignored=1
done

local_cwd="$pane_cwd"
remote_cwd=""
if [[ "$is_local" == "true" ]]
then
  local_cwd="${reported_cwd:-$pane_cwd}"
else
  remote_cwd="$reported_cwd"
fi
[[ -d "$local_cwd" ]] || local_cwd="$HOME"

# The ssh process of the pane, for its exact arguments: the only processes
# to look at are ssh's, and the pane's carry its ZELLIJ_PANE_ID
ssh_pid() {
  local pid parent
  while read -r pid
  do
    grep -qzx "ZELLIJ_PANE_ID=${origin_id}" "/proc/${pid}/environ" 2>/dev/null || continue
    grep -qzx "ZELLIJ_SESSION_NAME=${session}" "/proc/${pid}/environ" 2>/dev/null || continue
    # Skip ProxyJump/ProxyCommand children of another ssh
    parent=$(awk '{ print $4 }' "/proc/${pid}/stat" 2>/dev/null)
    [[ "$(cat "/proc/${parent}/comm" 2>/dev/null)" != "ssh" ]] || continue
    printf '%s\n' "$pid"
    return 0
  done < <(pgrep -u "$(id -u)" -x ssh)
  return 1
}

start_cmd=""
if [[ "$program" == "ssh" && -z "$ignored" ]] && pid=$(ssh_pid)
then
  if ssh_command=$(strip_command "$pid" "$command") && [[ -n "$ssh_command" ]]
  then
    if [[ -n "$remote_cwd" ]]
    then
      remote="cd \"${remote_cwd}\" 2>/dev/null || cd \"${remote_cwd%/*}\"; exec \${SHELL:-/usr/bin/env sh} -l"
      ssh_command+=" -t '${remote}'"
    fi
    escaped=${ssh_command//\'/\'\\\'\'}
    # Fall back to a local shell when ssh ends (timeout, Ctrl-C)
    start_cmd="echo -e '🧙👉 Running \\e[34;1m\$ ${escaped}\\e[0m'; trap '${SHELL:-sh}' EXIT INT; ${ssh_command}"
  fi
fi

zellij action focus-pane-id "terminal_${origin_id}"
case "$mode" in
  tab)
    if [[ -n "$start_cmd" ]]
    then
      zellij action new-tab --cwd "$local_cwd" --close-on-exit -- bash -c "$start_cmd"
    else
      zellij action new-tab --cwd "$local_cwd"
    fi
    ;;
  *)
    if [[ -n "$start_cmd" ]]
    then
      zellij action new-pane --direction "$mode" --cwd "$local_cwd" --close-on-exit \
        -- bash -c "$start_cmd"
    else
      zellij action new-pane --direction "$mode" --cwd "$local_cwd"
    fi
    ;;
esac
