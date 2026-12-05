# Names zellij tabs for zellij's own tab bar: "ICON COMMAND", or only the
# icon in compact mode. The bar adds the agent state marker itself (OSC
# 7501). Sessions that run zellij-agentbar are left alone: it draws the
# tabs on its own.
#
#   zj-tabnames          name the tabs after their focused pane's command
#   zj-tabnames toggle   switch the session between full and compact names
#
# ZJ_TAB_ICONS names a file of `COMMAND<TAB>AGENT<TAB>ICON` lines (AGENT
# empty for any) and ZJ_TAB_DEFAULT_ICON the icon of other commands.

[[ -n "${ZELLIJ_SESSION_NAME:-}" ]] || exit 0

state_dir="${XDG_RUNTIME_DIR:-/tmp}/zj-tabnames"
compact_flag="${state_dir}/${ZELLIJ_SESSION_NAME}.compact"

panes=$(zellij action list-panes -a -j)
if jq -e 'any(.[]; .is_plugin and ((.plugin_url // "") | test("zellij-agentbar")))' \
  <<< "$panes" > /dev/null
then
  exit 0
fi

if [[ "${1:-}" == toggle ]]
then
  mkdir -p "$state_dir"
  if [[ -e "$compact_flag" ]]
  then
    rm -f "$compact_flag"
  else
    touch "$compact_flag"
  fi
fi
compact=""
[[ ! -e "$compact_flag" ]] || compact=1

declare -A icons=()
if [[ -r "${ZJ_TAB_ICONS:-}" ]]
then
  while IFS=$'\t' read -r command agent icon
  do
    icons["${command}:${agent}"]="$icon"
  done < "$ZJ_TAB_ICONS"
fi
default_icon="${ZJ_TAB_DEFAULT_ICON:-}"

# Our own names: zellij's "Tab #N", or one that starts with a known icon.
# Tabs renamed by hand keep their name.
ours() {
  local name="$1" icon
  [[ "$name" != "Tab #"* ]] || return 0
  [[ -z "$default_icon" || "$name" != "$default_icon"* ]] || return 0
  for icon in "${icons[@]}"
  do
    [[ -z "$icon" || "$name" != "$icon"* ]] || return 0
  done
  return 1
}

# One line per tab: id, name, the focused tiled terminal pane's foreground
# command and the agent (OSC 7501 app) it reports
while IFS=$'\t' read -r tab_id tab_name command agent
do
  ours "$tab_name" || continue
  read -r program _ <<< "$command"
  program="${program##*/}"
  program="${program:-zsh}"
  icon="${icons["${program}:${agent}"]:-${icons["${program}:"]:-$default_icon}}"
  if [[ -n "$compact" ]]
  then
    name="$icon"
  else
    name="${icon:+$icon }${program}"
  fi
  if [[ "$name" != "$tab_name" ]]
  then
    zellij action rename-tab --tab-id "$tab_id" "$name"
  fi
done < <(jq -r '
  [.[] | select(.is_plugin | not) | select(.is_floating | not)]
  | group_by(.tab_id)[]
  | (first(.[] | select(.is_focused)) // .[0])
  | [
      .tab_id,
      .tab_name,
      (.pane_command // ""),
      (first(.program_status[]? | .app // empty) // "")
    ]
  | @tsv' <<< "$panes")
