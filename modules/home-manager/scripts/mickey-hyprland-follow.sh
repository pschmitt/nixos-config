#!/usr/bin/env bash
# Restart the given user units when they still talk to a Hyprland instance
# that is gone, e.g. after Hyprland crashed and restarted in the same session.
# Units already started for the current instance are left alone.

current_signature() {
  systemctl --user show-environment |
    sed -n 's/^HYPRLAND_INSTANCE_SIGNATURE=//p'
}

unit_signature() {
  local pid
  pid="$(systemctl --user show -P MainPID "$1")"
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
  tr '\0' '\n' <"/proc/${pid}/environ" 2>/dev/null |
    sed -n 's/^HYPRLAND_INSTANCE_SIGNATURE=//p'
}

main() {
  local signature="" attempt unit theirs

  # The session publishes the new instance a moment after its directory
  # appears; wait until it is published and its socket accepts connections.
  for ((attempt = 0; attempt < 60; attempt++)); do
    signature="$(current_signature)"
    if [[ -n "$signature" && -S "${XDG_RUNTIME_DIR}/hypr/${signature}/.socket.sock" ]]
    then
      break
    fi
    signature=""
    sleep 0.5
  done

  if [[ -z "$signature" ]]
  then
    echo "No live Hyprland instance published; nothing to do" >&2
    return 0
  fi

  for unit in "$@"
  do
    systemctl --user --quiet is-active "$unit" || continue
    theirs="$(unit_signature "$unit")" || continue
    if [[ -n "$theirs" && "$theirs" != "$signature" ]]
    then
      echo "Restarting ${unit}: it still uses Hyprland ${theirs}"
      systemctl --user restart "$unit"
    fi
  done
}

main "$@"
