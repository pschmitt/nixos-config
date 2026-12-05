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

# The processes of the origin pane carry its ZELLIJ_PANE_ID
pane_pids() {
  local env pid
  for env in /proc/[0-9]*/environ
  do
    grep -qzx "ZELLIJ_PANE_ID=${origin_id}" "$env" 2>/dev/null || continue
    grep -qzx "ZELLIJ_SESSION_NAME=${session}" "$env" 2>/dev/null || continue
    pid="${env#/proc/}"
    printf '%s\n' "${pid%/environ}"
  done | sort -n
}

argv0() {
  local -a argv
  mapfile -d '' -t argv < "/proc/$1/cmdline" 2>/dev/null || return 1
  printf '%s\n' "${argv[0]##*/}"
}

ssh_pid=""
ignored=""
while read -r pid
do
  [[ -n "$pid" ]] || continue
  name=$(argv0 "$pid") || continue
  comm=$(cat "/proc/$pid/comm" 2>/dev/null) || continue
  for program in "${IGNORE_PROGRAMS[@]}"
  do
    if [[ "$name" == "$program" || "$comm" == "$program" ]]
    then
      ignored=1
    fi
  done
  if [[ -z "$ssh_pid" && "$name" == "ssh" ]]
  then
    # Skip ProxyJump/ProxyCommand children of another ssh
    parent=$(awk '{ print $4 }' "/proc/$pid/stat" 2>/dev/null)
    if [[ "$(argv0 "$parent" 2>/dev/null)" != "ssh" ]]
    then
      ssh_pid="$pid"
    fi
  fi
done < <(pane_pids)

cwd_json=$(jq -c '.command_state.cwd // empty' <<< "$origin")
local_cwd=$(jq -r '.pane_cwd // empty' <<< "$origin")
remote_cwd=""
if [[ -n "$cwd_json" ]]
then
  if [[ "$(jq -r .is_local <<< "$cwd_json")" == "true" ]]
  then
    local_cwd=$(jq -r .path <<< "$cwd_json")
  else
    remote_cwd=$(jq -r .path <<< "$cwd_json")
  fi
fi
[[ -d "$local_cwd" ]] || local_cwd="$HOME"

start_cmd=""
if [[ -n "$ssh_pid" && -z "$ignored" ]]
then
  mapfile -d '' -t argv < "/proc/${ssh_pid}/cmdline"
  if ssh_command=$(strip_command "$ssh_pid" "${argv[*]}") && [[ -n "$ssh_command" ]]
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
