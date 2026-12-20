#!/usr/bin/env bash

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTION…] SUMMARY [BODY]

notify-send stand-in for headless hosts: renders the notification as
an OSC 99 terminal notification (kitty's desktop notification
protocol) so the outer terminal displays it. Inside tmux the sequence
is wrapped in a DCS passthrough (needs 'allow-passthrough on').

Options (same as libnotify's notify-send):
  -u, --urgency=LEVEL         low, normal, critical
  -t, --expire-time=TIME      Timeout in milliseconds; 0 = never expire
  -a, --app-name=APP_NAME     Name of the application
  -i, --icon=ICON             Icon name, or an image file (PNG, JPEG, GIF)
  -c, --category=TYPE[,TYPE…] Notification category
  -e, --transient             Accepted; terminals do not persist anyway
  -h, --hint=TYPE:NAME:VALUE  Extra data; see below
  -p, --print-id              Print the notification ID
  -r, --replace-id=REPLACE_ID ID of the notification to replace
  -w, --wait                  Wait for the notification to be closed
  -A, --action=[NAME=]Text    Add a button; prints NAME when it is
                              pressed. The action "default" is a tap
                              on the notification instead
  -?, --help                  Show this help
  -v, --version               Print version information

Hints understood: string:x-canonical-private-synchronous (replaces
the previous notification of the same group), string:sound-name,
boolean:suppress-sound, string:image-path (icon name or file),
string:desktop-entry (application icon). Others are accepted and
ignored.

With actions or --wait, the terminal reports the tap, the pressed
button and the closing back (a=report, c=1), and notify-send waits for
them like libnotify's does. tmux does not pass these reports on, so
inside tmux (and in terminals that do not answer an OSC 99 query)
notify-send shows the buttons and returns at once.

The notification goes to stderr when it is a terminal, else to
/dev/tty; without a terminal it is dropped and the exit status is
still 0.
EOF
}

# Base64 without line wrapping, as OSC 99 expects for e=1 and keys
# like f, n, s, t.
b64() {
  printf '%s' "$1" | base64 -w0
}

# Reduce a string to OSC 99 identifier characters [a-zA-Z0-9-_+.].
identifier() {
  printf '%s' "${1//[!a-zA-Z0-9_+.-]/_}"
}

# Allocate a numeric notification id, persisting a monotonic counter
# under XDG_RUNTIME_DIR (falling back to XDG_CACHE_HOME, then $HOME).
next_id() {
  local dir state current
  dir="${XDG_RUNTIME_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}}/notify-send-osc"
  mkdir -p "$dir" 2>/dev/null || true
  state="$dir/next-id"
  current="$(cat "$state" 2>/dev/null || true)"
  current="${current//[!0-9]/}"
  if [[ -z "$current" || "$current" -lt 1 ]]
  then
    current="1"
  fi
  printf '%s' "$(( current + 1 ))" >"$state" 2>/dev/null || true
  printf '%s\n' "$current"
}

# Is the terminal device $1 a tmux pane? TMUX alone is not enough:
# wrappers (agent harnesses, env -i, sudo) strip it, and a bare OSC 99
# is then swallowed by tmux. So also match the device against tmux's
# pane list, which needs no environment at all.
is_tmux_pane() {
  local dev="$1" pane_tty

  if [[ -n "${TMUX:-}" || "${TERM:-}" == tmux* ]]
  then
    return 0
  fi

  if [[ -z "$dev" ]] || ! command -v tmux >/dev/null 2>&1
  then
    return 1
  fi

  while IFS= read -r pane_tty
  do
    if [[ "$pane_tty" == "$dev" ]]
    then
      return 0
    fi
  done < <(tmux list-panes -a -F '#{pane_tty}' 2>/dev/null || true)
  return 1
}

# Print the device of the controlling terminal (/dev/pts/N). Opening
# /dev/tty does not reveal it, so ask stdin or stdout, then decode
# tty_nr from /proc (Unix98 ptys have majors 136-143).
controlling_tty() {
  local fd stat nr major minor
  for fd in 0 1
  do
    if [[ -t "$fd" ]]
    then
      tty <&"$fd" 2>/dev/null && return 0
    fi
  done
  stat="$(cat "/proc/$$/stat" 2>/dev/null)" || return 0
  # tty_nr is field 7: state, ppid, pgrp, session, tty_nr follow the
  # parenthesised command name.
  read -r _ _ _ _ nr _ <<<"${stat##*) }"
  major=$(( (nr >> 8) & 0xfff ))
  minor=$(( (nr & 0xff) | ((nr >> 12) & 0xfff00) ))
  if [[ "$major" -ge 136 && "$major" -le 143 ]]
  then
    printf '/dev/pts/%s\n' "$(( (major - 136) * 256 + minor ))"
  fi
}

# Wrap an escape sequence for tmux: ESC P tmux ; payload with every
# ESC doubled, terminated by ST.
tmux_wrap() {
  local esc=$'\e' st=$'\e\\'
  printf '%sPtmux;%s%s' "$esc" "${1//$esc/$esc$esc}" "$st"
}

# Most bytes of an icon file sent as data (the terminal's limit).
MAX_ICON_BYTES=1048576

# Whether the terminal answers an OSC 99 query (p=?) with report
# support, within a second. Terminals without OSC 99 stay silent, and
# waiting for their reports would block forever.
terminal_reports() {
  local saved reply="" bs=$'\\'
  saved="$(stty -g </dev/tty)" || return 1
  stty -icanon -echo min 0 time 10 </dev/tty
  printf '\e]99;i=nso-probe:p=?;\e%s' "$bs" >/dev/tty
  IFS= read -r -d "$bs" -t 1 reply </dev/tty || true
  stty "$saved" </dev/tty
  [[ "$reply" == *$'\e]99;i=nso-probe:p=?;'* && "$reply" == *report* ]]
}

# Read the terminal's reports about notification $1 from /dev/tty until
# it closes, and print the chosen action: the name of the pressed
# button (the remaining arguments, in order) or "default" for a tap
# when $2 is 1. Other input that arrives meanwhile is dropped.
wait_for_reports() {
  local wire_id="$1" has_default="$2"
  shift 2
  local -a names=("$@")
  local saved chunk meta payload chosen="" timeout=""

  saved="$(stty -g </dev/tty)" || return 0
  # shellcheck disable=SC2064 # restore exactly this state
  trap "stty '$saved' </dev/tty; exit 130" INT TERM
  stty -icanon -echo min 1 time 0 </dev/tty

  # Reports end with ST (ESC \\): read up to each backslash.
  local bs=$'\\'
  while IFS= read -r -d "$bs" ${timeout:+-t "$timeout"} chunk </dev/tty
  do
    if [[ "$chunk" != *$'\e]99;'* ]]
    then
      continue
    fi
    chunk="${chunk##*$'\e]99;'}"
    chunk="${chunk%$'\e'}"
    meta="${chunk%%;*}"
    payload="${chunk#*;}"
    if [[ ":${meta}:" != *":i=${wire_id}:"* ]]
    then
      continue
    fi
    if [[ ":${meta}:" == *":p=close:"* ]]
    then
      break
    fi
    if [[ "$payload" =~ ^[0-9]+$ ]] \
      && [[ "$payload" -ge 1 && "$payload" -le "${#names[@]}" ]]
    then
      chosen="${names[payload - 1]}"
    elif [[ -z "$payload" && "$has_default" -eq 1 ]]
    then
      chosen="default"
    fi
    # The close report follows the activation right away.
    timeout=2
  done

  stty "$saved" </dev/tty
  trap - INT TERM
  if [[ -n "$chosen" ]]
  then
    printf '%s\n' "$chosen"
  fi
}

main() {
  local app_name="notify-send"
  local urgency_name="normal"
  local expire_time="-1"
  local icon=""
  local category=""
  local replace_id=""
  local print_id=0
  local sync_group=""
  local sound=""
  local summary=""
  local body=""
  local app_icon=""
  local wait=0
  local has_default=0
  local -a buttons=()
  local -a action_names=()
  local arg value

  while [[ "$#" -gt 0 ]]
  do
    arg="$1"
    value=""
    # Split --long=value and -xVALUE forms into option and value.
    case "$arg" in
      --)
        shift
        break
        ;;
      --*=*)
        value="${arg#*=}"
        arg="${arg%%=*}"
        ;;
      -[utaichrA]?*)
        value="${arg:2}"
        arg="${arg:0:2}"
        ;;
    esac

    case "$arg" in
      -u|--urgency|-t|--expire-time|-a|--app-name|-i|--icon|-c|--category|\
      -h|--hint|-r|--replace-id|-A|--action)
        if [[ -z "$value" && "$1" == "$arg" ]]
        then
          if [[ "$#" -lt 2 ]]
          then
            printf 'Missing argument for %s\n' "$arg" >&2
            return 1
          fi
          value="$2"
          shift
        fi
        ;;
    esac

    case "$arg" in
      -\?|--help)
        usage
        return 0
        ;;
      -v|--version)
        printf 'notify-send 0.8.6 (OSC 99 shim)\n'
        return 0
        ;;
      -u|--urgency)
        urgency_name="$value"
        ;;
      -t|--expire-time)
        expire_time="$value"
        ;;
      -a|--app-name)
        app_name="$value"
        ;;
      -i|--icon)
        icon="$value"
        ;;
      -c|--category)
        category="$value"
        ;;
      -r|--replace-id)
        replace_id="$value"
        ;;
      -h|--hint)
        case "$value" in
          string:x-canonical-private-synchronous:*|\
          string:synchronous:*|string:private-synchronous:*)
            sync_group="${value#*:*:}"
            ;;
          string:sound-name:*)
            sound="${value#*:*:}"
            ;;
          boolean:suppress-sound:true|boolean:suppress-sound:1)
            sound="silent"
            ;;
          string:image-path:*|string:image_path:*)
            if [[ -z "$icon" ]]
            then
              icon="${value#*:*:}"
            fi
            ;;
          string:desktop-entry:*)
            app_icon="${value#*:*:}"
            ;;
        esac
        ;;
      -A|--action)
        # [NAME=]Text: the terminal shows Text; "default" is the tap.
        local action_name="${value%%=*}"
        if [[ "$action_name" == "default" ]]
        then
          has_default=1
        else
          action_names+=("$action_name")
          buttons+=("${value#*=}")
        fi
        ;;
      -p|--print-id)
        print_id=1
        ;;
      -w|--wait)
        wait=1
        ;;
      -e|--transient)
        ;;
      -?*)
        printf 'Unknown option %s\n' "$1" >&2
        return 1
        ;;
      *)
        break
        ;;
    esac
    shift
  done

  if [[ "$#" -gt 0 ]]
  then
    summary="$1"
    shift
  fi
  if [[ "$#" -gt 0 ]]
  then
    body="$1"
    shift
  fi
  if [[ -z "$summary" ]]
  then
    printf 'No summary specified.\n' >&2
    return 1
  fi
  if [[ "$#" -gt 0 ]]
  then
    printf 'Invalid number of options.\n' >&2
    return 1
  fi

  local urgency
  case "$urgency_name" in
    low|0) urgency="0" ;;
    normal|1) urgency="1" ;;
    critical|2) urgency="2" ;;
    *)
      printf 'Unknown urgency %s specified. Known urgency levels: ' \
        "$urgency_name" >&2
      printf '"low", "normal" and "critical".\n' >&2
      return 1
      ;;
  esac

  if [[ ! "$expire_time" =~ ^-?[0-9]+$ ]]
  then
    printf 'Invalid expire time: %s\n' "$expire_time" >&2
    return 1
  fi

  if [[ -n "$replace_id" && ! "$replace_id" =~ ^[0-9]+$ ]]
  then
    printf 'Invalid replace id: %s\n' "$replace_id" >&2
    return 1
  fi

  local id="${replace_id:-$(next_id)}"

  # The wire id must be unique across every host sharing the outer
  # terminal (kitty replaces notifications with an equal id), so
  # prefix the numeric libnotify-style id with the host name.
  local host="${HOSTNAME:-$(uname -n)}"
  local wire_id
  if [[ -n "$sync_group" ]]
  then
    wire_id="$(identifier "nso-${host}-sync-${sync_group}")"
  else
    wire_id="$(identifier "nso-${host}-${id}")"
  fi

  # Pick the terminal: stderr if it is one, otherwise the controlling
  # terminal, so scripts that capture stderr still notify like the
  # real notify-send does.
  local fd dev=""
  if [[ -t 2 ]]
  then
    fd=2
    dev="$(tty <&2 2>/dev/null || true)"
  elif { exec {fd}>/dev/tty; } 2>/dev/null
  then
    dev="$(controlling_tty)"
  else
    fd=""
  fi

  if [[ -z "$fd" ]]
  then
    if [[ "$print_id" -eq 1 ]]
    then
      printf '%s\n' "$id"
    fi
    return 0
  fi

  local in_tmux=0
  if is_tmux_pane "$dev"
  then
    in_tmux=1
  fi
  # Ask for reports only when they can be read: tmux drops them, and
  # unread they would end up as typed input.
  local listen=0
  if [[ ( "$wait" -eq 1 || "$has_default" -eq 1 || "${#buttons[@]}" -gt 0 ) \
    && "$in_tmux" -eq 0 && -n "$dev" ]] && terminal_reports
  then
    listen=1
  fi

  local meta
  meta="i=${wire_id}:e=1:u=${urgency}:f=$(b64 "$app_name")"
  if [[ "$expire_time" -ge 0 ]]
  then
    meta+=":w=${expire_time}"
  fi
  # A file is sent as icon data; anything else is an icon name.
  local icon_data=""
  if [[ -n "$icon" && "$icon" == */* ]]
  then
    icon="${icon/#\~/$HOME}"
    # Terminals take PNG, JPEG and GIF: render SVG icons to PNG.
    local png=""
    if [[ "${icon,,}" == *.svg || "${icon,,}" == *.svgz ]] && [[ -r "$icon" ]]
    then
      png="$(mktemp)"
      if rsvg-convert -w 256 -h 256 --keep-aspect-ratio -f png \
        -o "$png" "$icon" 2>/dev/null
      then
        icon="$png"
      fi
    fi
    if [[ -f "$icon" && -r "$icon" ]] \
      && [[ "$(stat -L -c %s "$icon")" -le "$MAX_ICON_BYTES" ]]
    then
      icon_data="$(base64 -w0 <"$icon")"
      # The terminal caches the data under g, keyed by its content.
      meta+=":g=nso-$(sha256sum <"$icon" | cut -c1-32)"
    fi
    if [[ -n "$png" ]]
    then
      rm -f "$png"
    fi
  elif [[ -n "$icon" ]]
  then
    meta+=":n=$(b64 "$icon")"
  fi
  if [[ -n "$app_icon" ]]
  then
    meta+=":N=$(b64 "$app_icon")"
  fi
  if [[ -n "$category" ]]
  then
    local type
    local -a types
    IFS=, read -r -a types <<<"$category"
    for type in "${types[@]}"
    do
      meta+=":t=$(b64 "$type")"
    done
  fi
  if [[ -n "$sound" ]]
  then
    meta+=":s=$(b64 "$sound")"
  fi
  if [[ "$listen" -eq 1 ]]
  then
    meta+=":a=focus,report:c=1"
  fi

  # Chunks after the title: TYPE and base64 payload. Every chunk but
  # the last has d=0, so the terminal shows the notification once.
  local -a chunk_types=() chunk_payloads=()
  local offset
  for (( offset = 0; offset < ${#icon_data}; offset += 4096 ))
  do
    chunk_types+=(icon)
    chunk_payloads+=("${icon_data:offset:4096}")
  done
  if [[ "${#buttons[@]}" -gt 0 ]]
  then
    # Buttons are separated by U+2028 (LINE SEPARATOR).
    local joined="" button sep=$'\xe2\x80\xa8'
    for button in "${buttons[@]}"
    do
      joined+="${joined:+$sep}${button}"
    done
    chunk_types+=(buttons)
    chunk_payloads+=("$(b64 "$joined")")
  fi
  if [[ -n "$body" ]]
  then
    chunk_types+=(body)
    chunk_payloads+=("$(b64 "$body")")
  fi

  local seq more="" i
  if [[ "${#chunk_types[@]}" -gt 0 ]]
  then
    more=":d=0"
  fi
  seq=$'\e]99;'"${meta}${more}"';'"$(b64 "$summary")"$'\e\\'
  for i in "${!chunk_types[@]}"
  do
    more=":d=0"
    if [[ "$i" -eq $(( ${#chunk_types[@]} - 1 )) ]]
    then
      more=""
    fi
    seq+=$'\e]99;'"i=${wire_id}${more}:e=1:p=${chunk_types[i]};${chunk_payloads[i]}"$'\e\\'
  done

  if [[ "$in_tmux" -eq 1 ]]
  then
    seq="$(tmux_wrap "$seq")"
  fi
  printf '%s' "$seq" >&"$fd" || true

  if [[ "$print_id" -eq 1 ]]
  then
    printf '%s\n' "$id"
  fi
  if [[ "$listen" -eq 1 ]]
  then
    wait_for_reports "$wire_id" "$has_default" "${action_names[@]}"
  fi
  return 0
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
