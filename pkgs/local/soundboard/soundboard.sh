# soundboard — Nix-native replacement for the zhj-backed soundboard:: zsh
# helpers. Plays local sound files into the Meeting Microphone: the stream is
# tagged meeting-mic.feed and linked by the meeting-mic WirePlumber script.
# A separate playback stream makes clips audible locally without mic sidetone.
#
# `soundboard tts` speaks text through Home Assistant Cloud TTS into the same
# streams. The kitchen (Home Assistant), --remote (scp) and download (yt-dlp)
# paths of the zsh original are intentionally not ported.

shopt -s nullglob

SOUNDBOARD_DIR="${SOUNDBOARD_DIR:-${HOME}/Music/Soundboard}"
SOUNDBOARD_VOLUME="${SOUNDBOARD_VOLUME:-70}" # percent

# Routing is declared in Home Manager. Keep this command for existing callers.
connect() {
  return 0
}

# ── Sounds ─────────────────────────────────────────────────────────────────
list_sounds() {
  local filter="${1:-.}" f base
  for f in "$SOUNDBOARD_DIR"/*
  do
    [[ -e "$f" ]] || continue
    base="${f##*/}" # filename
    base="${base%%.*}" # strip extension (from first dot, as the original did)
    if grep -qE -- "$filter" <<< "$base"
    then
      echo "$base"
    fi
  done
}

resolve_sound() {
  local name="$1"
  if [[ -f "$name" ]]
  then
    echo "$name"
    return 0
  fi
  local matches=("$SOUNDBOARD_DIR"/*"$name"*)
  if [[ "${#matches[@]}" -eq 0 ]]
  then
    return 1
  fi
  echo "${matches[0]}"
}

sb_play() {
  local name="$1" file volume
  if [[ -z "$name" ]]
  then
    echo "Usage: soundboard play SOUND" >&2
    return 2
  fi

  if ! file="$(resolve_sound "$name")"
  then
    echo "No sound found for '$name'" >&2
    list_sounds >&2
    return 1
  fi

  connect

  volume="$(awk -v v="$SOUNDBOARD_VOLUME" 'BEGIN { print v / 100.0 }')"
  pw-play --volume "$volume" \
    --properties '{ node.autoconnect = false, meeting-mic.feed = true }' \
    "$file" &
  local meeting_playback=$!
  pw-play --volume "$volume" "$file"
  wait "$meeting_playback"
}

sb_random() {
  if [[ "$#" -eq 0 ]]
  then
    echo "Usage: soundboard random SOUND [SOUND...]" >&2
    return 2
  fi
  local idx=$(( RANDOM % $# ))
  local -a choices=("$@")
  sb_play "${choices[$idx]}"
}

sb_stop() {
  killall pw-play 2>/dev/null || true
}

# ── TTS (Home Assistant Cloud) ─────────────────────────────────────────────
HASS_SECRET_DIRS=("${HOME}/.config/sops-nix/secrets/home-assistant" /run/secrets/home-assistant)

hass_secret() {
  local name="$1" dir
  for dir in "${HASS_SECRET_DIRS[@]}"
  do
    if [[ -r "${dir}/${name}" ]]
    then
      cat "${dir}/${name}"
      return 0
    fi
  done
  return 1
}

tts_language() {
  case "$1" in
    en) echo en-US ;;
    uk) echo en-GB ;;
    de) echo de-DE ;;
    fr) echo fr-FR ;;
    es) echo es-ES ;;
    it) echo it-IT ;;
    nl) echo nl-NL ;;
    pt) echo pt-PT ;;
    pl) echo pl-PL ;;
    ru) echo ru-RU ;;
    zh) echo zh-CN ;;
    ja) echo ja-JP ;;
    *) echo "$1" ;;
  esac
}

tts_voice() {
  local language="$1" gender="$2"
  if [[ "$gender" == male ]]
  then
    case "$language" in
      en-US) echo GuyNeural ;;
      en-GB) echo RyanNeural ;;
      de-DE) echo ConradNeural ;;
      fr-FR) echo HenriNeural ;;
      es-ES) echo AlvaroNeural ;;
      it-IT) echo DiegoNeural ;;
      nl-NL) echo MaartenNeural ;;
      pt-PT) echo DuarteNeural ;;
      pl-PL) echo MarekNeural ;;
      ru-RU) echo DmitryNeural ;;
      zh-CN) echo YunxiNeural ;;
      ja-JP) echo KeitaNeural ;;
      *)
        echo "No male voice configured for language: $language" >&2
        return 2
        ;;
    esac
    return 0
  fi
  case "$language" in
    de-DE) echo KatjaNeural ;;
    en-GB) echo SoniaNeural ;;
    fr-FR) echo DeniseNeural ;;
    es-ES) echo ElviraNeural ;;
    it-IT) echo ElsaNeural ;;
    nl-NL) echo ColetteNeural ;;
    pt-PT) echo RaquelNeural ;;
    pl-PL) echo ZofiaNeural ;;
    ru-RU) echo SvetlanaNeural ;;
    zh-CN) echo XiaoxiaoNeural ;;
    ja-JP) echo NanamiNeural ;;
    *) echo JennyNeural ;;
  esac
}

sb_tts() {
  local usage="Usage: soundboard tts [--lang LANG] [--gender m|f] [--no-play] TEXT"
  local lang=en gender=female noplay=""
  while [[ "$#" -gt 0 ]]
  do
    case "$1" in
      -l | --lang | --language)
        lang="${2:?$usage}"
        shift 2
        ;;
      --gender)
        case "${2:?$usage}" in
          m | male) gender=male ;;
          f | female) gender=female ;;
          *)
            echo "Invalid gender: $2" >&2
            return 2
            ;;
        esac
        shift 2
        ;;
      -P | --no-play)
        noplay=1
        shift
        ;;
      -h | --help)
        echo "$usage"
        return 0
        ;;
      --)
        shift
        break
        ;;
      -*)
        echo "Unknown option: $1" >&2
        return 2
        ;;
      *)
        break
        ;;
    esac
  done

  local text="$*"
  if [[ -z "$text" ]]
  then
    echo "$usage" >&2
    return 2
  fi

  local server token
  server="${HASS_SERVER:-$(hass_secret server || true)}"
  token="${HASS_TOKEN:-$(hass_secret token || true)}"
  if [[ -z "$server" || -z "$token" ]]
  then
    echo "Home Assistant server or token not found" >&2
    return 1
  fi

  local language voice
  language="$(tts_language "$lang")"
  voice="$(tts_voice "$language" "$gender")" || return 2

  local payload url
  payload="$(jq --null-input \
    --arg message "$text" \
    --arg language "$language" \
    --arg voice "$voice" \
    '{platform: "cloud", message: $message, language: $language, options: {voice: $voice}}')"

  # The token goes to curl through stdin, never through its arguments.
  if ! url="$(printf 'header = "Authorization: Bearer %s"\n' "$token" \
    | curl -fsSL --config - \
      -H 'Content-Type: application/json' \
      --data "$payload" \
      "${server%/}/api/tts_get_url" \
    | jq -er '.url')"
  then
    echo "Failed to get a TTS URL from Home Assistant" >&2
    return 1
  fi

  local file
  file="$(mktemp --suffix=.mp3)"
  if ! printf 'header = "Authorization: Bearer %s"\n' "$token" \
    | curl -fsSL --config - -o "$file" "$url"
  then
    echo "Failed to download TTS audio" >&2
    rm -f "$file"
    return 1
  fi

  if [[ -n "$noplay" ]]
  then
    echo "$file"
    return 0
  fi

  local rc=0
  sb_play "$file" || rc=$?
  rm -f "$file"
  return "$rc"
}

case "${1:-}" in
  play)
    shift
    sb_play "${1:-}"
    ;;
  random)
    shift
    sb_random "$@"
    ;;
  list)
    shift
    list_sounds "${1:-}"
    ;;
  tts)
    shift
    sb_tts "$@"
    ;;
  stop)
    shift
    sb_stop
    ;;
  connect)
    shift
    connect
    ;;
  "" | -h | --help | help)
    echo "Usage: soundboard {play SOUND|tts [--lang LANG] TEXT|random SOUND...|list [FILTER]|stop|connect}" >&2
    [[ "${1:-}" == "" ]] && exit 2 || exit 0
    ;;
  *)
    echo "Unknown command: $1" >&2
    exit 2
    ;;
esac

# vim: set ft=sh et ts=2 sw=2 :
