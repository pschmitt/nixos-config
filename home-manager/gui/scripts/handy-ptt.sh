#!/usr/bin/env bash
# Push-to-talk for Handy: pause what is playing while dictating.

usage() {
  cat <<EOF
Usage: $(basename "$0") start|stop

  start  Pause playing media players, then start recording
  stop   Stop recording, then resume the players paused by start
EOF
}

state_file() {
  printf '%s/handy-ptt-paused\n' "${XDG_RUNTIME_DIR:-/tmp}"
}

pause_players() {
  local player
  local state
  state="$(state_file)"
  : > "$state"

  while read -r player
  do
    if [[ "$(playerctl -p "$player" status 2>/dev/null)" == "Playing" ]]
    then
      playerctl -p "$player" pause 2>/dev/null && \
        printf '%s\n' "$player" >> "$state"
    fi
  done < <(playerctl -l 2>/dev/null)
}

resume_players() {
  local player
  local state
  state="$(state_file)"
  [[ -f "$state" ]] || return 0

  while read -r player
  do
    playerctl -p "$player" play 2>/dev/null || true
  done < "$state"
  rm -f "$state"
}

main() {
  case "${1:-}" in
    -h|--help)
      usage
      return 0
      ;;
    start)
      pause_players
      handy --toggle-transcription
      ;;
    stop)
      handy --toggle-transcription
      resume_players
      ;;
    *)
      usage >&2
      return 2
      ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
