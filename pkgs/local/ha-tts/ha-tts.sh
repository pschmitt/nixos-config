# ha-tts — speak text with Home Assistant Cloud TTS: writes an MP3 and prints
# its path. HASS_SERVER and HASS_TOKEN override the sops-nix secret files.
# Shared by `soundboard tts` and the zsh `tts` function.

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

main() {
  local usage="Usage: ha-tts [--lang LANG] [--gender m|f] [--voice VOICE] [-o FILE] TEXT"
  local lang=en gender=female voice="" output=""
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
      -V | --voice)
        voice="${2:?$usage}"
        shift 2
        ;;
      -o | --output)
        output="${2:?$usage}"
        shift 2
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

  local language
  # A full Azure voice (en-US-JennyNeural) carries its language.
  if [[ "$voice" =~ ^([a-z]{2}-[A-Z]{2})-(.+)$ ]]
  then
    language="${BASH_REMATCH[1]}"
    voice="${BASH_REMATCH[2]}"
  else
    language="$(tts_language "$lang")"
  fi
  if [[ -z "$voice" ]]
  then
    voice="$(tts_voice "$language" "$gender")" || return 2
  fi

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

  [[ -n "$output" ]] || output="$(mktemp --suffix=.mp3)"
  if ! printf 'header = "Authorization: Bearer %s"\n' "$token" \
    | curl -fsSL --config - -o "$output" "$url"
  then
    echo "Failed to download TTS audio" >&2
    rm -f "$output"
    return 1
  fi

  echo "$output"
}

main "$@"

# vim: set ft=sh et ts=2 sw=2 :
