#!/usr/bin/env bash
# Push-to-talk for a dictation app (Handy, Vocalinux, TuxTalk, ...).
#
# While the key is held, playing media is paused and the microphone is
# unlinked from the "Meeting Microphone" (meeting_source, see soundboard.nix
# and wireplumber/meeting-mic.lua), so a Teams or Zoom call hears silence
# instead of the dictation. The dictation app must record the denoised
# microphone (rnnoise_source) directly.
#
# A muted microphone (the mic-mute key mutes the physical mic, RNNoise's
# capture node and rnnoise_source, see obs-control) is unmuted for the
# dictation only after the meeting mic is cut off, and muted again before it
# is relinked, so the call never hears it. Everything is restored on release.

PAUSE_KEY="meeting-mic.paused"

usage() {
  cat <<EOF
Usage: $(basename "$0") start|stop COMMAND [ARGS...]

  start  Pause playing media players and the meeting mic, then run
         COMMAND (the dictation app's start or toggle command)
  stop   Run COMMAND (the app's stop or toggle command), then resume the
         players paused by start and the meeting mic
EOF
}

state_file() {
  printf '%s/dictation-ptt-%s\n' "${XDG_RUNTIME_DIR:-/tmp}" "$1"
}

pause_players() {
  local player
  local state
  state="$(state_file paused)"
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
  state="$(state_file paused)"
  [[ -f "$state" ]] || return 0

  while read -r player
  do
    playerctl -p "$player" play 2>/dev/null || true
  done < "$state"
  rm -f "$state"
}

pause_meeting_mic() {
  pw-metadata -n default 0 "$PAUSE_KEY" true >/dev/null || true
}

resume_meeting_mic() {
  pw-metadata -n default -d 0 "$PAUSE_KEY" >/dev/null || true
}

# The physical mic feeding RNNoise, RNNoise's capture node and rnnoise_source
# (the same chain obs-control mutes), muted ones only, as node ids.
muted_mic_chain() {
  pw-dump | jq -r '
    [.[] | select(.type == "PipeWire:Interface:Node"
      and .info.props["node.name"] == "capture.rnnoise_source") | .id] as $capture
    | [.[] | select(.type == "PipeWire:Interface:Link"
      and (.info["input-node-id"] as $id | $capture | index($id)))
      | .info["output-node-id"]] as $hardware
    | .[] | select(.type == "PipeWire:Interface:Node")
    | select((.info.props["node.name"] as $name
        | ["capture.rnnoise_source", "rnnoise_source"] | index($name))
        or (.id as $id | $hardware | index($id)))
    | select(any(.info.params.Props[]?; .mute == true))
    | .id'
}

unmute_mic() {
  local node
  local state
  state="$(state_file unmuted)"
  : > "$state"

  while read -r node
  do
    wpctl set-mute "$node" 0 && printf '%s\n' "$node" >> "$state"
  done < <(muted_mic_chain 2>/dev/null)
}

remute_mic() {
  local node
  local state
  state="$(state_file unmuted)"
  [[ -f "$state" ]] || return 0

  while read -r node
  do
    wpctl set-mute "$node" 1 || true
  done < "$state"
  rm -f "$state"
}

main() {
  local action="${1:-}"

  case "$action" in
    -h|--help)
      usage
      return 0
      ;;
    start|stop)
      shift
      ;;
    *)
      usage >&2
      return 2
      ;;
  esac

  if [[ $# -eq 0 ]]
  then
    usage >&2
    return 2
  fi

  case "$action" in
    start)
      pause_players
      pause_meeting_mic
      unmute_mic
      "$@"
      ;;
    stop)
      # Restore even if the app's stop command fails.
      "$@" || true
      remute_mic
      resume_meeting_mic
      resume_players
      ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
