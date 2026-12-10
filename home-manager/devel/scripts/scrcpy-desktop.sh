# Focus the scrcpy window of DEVICE if one is open, else start it.
# The window gets the fixed title "scrcpy (DEVICE)" so it can be found
# again. A per-device lock keeps a second launch from racing a session
# that is still connecting or reconnecting (no window yet).

usage() {
  echo "Usage: scrcpy-desktop DEVICE"
}

focus_hyprland() {
  local title="$1"
  local addr

  if [[ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] || ! command -v hyprctl >/dev/null
  then
    return 1
  fi

  # shellcheck disable=SC2016 # jq variable, not shell
  addr="$(hyprctl -j clients | \
    jq -er --arg title "$title" \
      '[.[] | select(.title == $title)][0].address // empty')" || return 1

  hyprctl dispatch "hl.dsp.focus({ window = 'address:${addr}' })" >/dev/null
}

focus_niri() {
  local title="$1"
  local id

  if [[ -z "${NIRI_SOCKET:-}" ]] || ! command -v niri >/dev/null
  then
    return 1
  fi

  # shellcheck disable=SC2016 # jq variable, not shell
  id="$(niri msg --json windows | \
    jq -er --arg title "$title" \
      '[.[] | select(.title == $title)][0].id // empty')" || return 1

  niri msg action focus-window --id "$id"
}

main() {
  local device="${1:-}"

  case "$device" in
    -h|--help)
      usage
      return 0
      ;;
    ""|*[!A-Za-z0-9_-]*)
      usage >&2
      return 2
      ;;
  esac

  local title="scrcpy (${device})"

  if focus_hyprland "$title" || focus_niri "$title"
  then
    return 0
  fi

  local lock="${XDG_RUNTIME_DIR:-/tmp}/scrcpy-desktop-${device}.lock"
  local rc=0

  # The lock is held for the whole session, reconnects included
  flock --nonblock --conflict-exit-code 75 "$lock" \
    zhj "scrcpy::${device} --notify -- --window-title='${title}'" || rc=$?

  if [[ "$rc" -eq 75 ]]
  then
    notify-send --app-name scrcpy --icon scrcpy \
      "$title" "Already connecting, the window opens once it is up" || true
    return 0
  fi

  return "$rc"
}

main "$@"
