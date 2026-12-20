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
  -i, --icon=ICON             Icon name (file paths are ignored)
  -c, --category=TYPE[,TYPE…] Notification category
  -e, --transient             Accepted; terminals do not persist anyway
  -h, --hint=TYPE:NAME:VALUE  Extra data; see below
  -p, --print-id              Print the notification ID
  -r, --replace-id=REPLACE_ID ID of the notification to replace
  -w, --wait                  Accepted; returns immediately
  -A, --action=[NAME=]Text    Add a button (clicks are not reported)
  -?, --help                  Show this help
  -v, --version               Print version information

Hints understood: string:x-canonical-private-synchronous (replaces
the previous notification of the same group), string:sound-name,
boolean:suppress-sound, string:image-path (as icon name). Others are
accepted and ignored.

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
  local -a buttons=()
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
        esac
        ;;
      -A|--action)
        # [NAME=]Text: the terminal shows Text.
        buttons+=("${value#*=}")
        ;;
      -p|--print-id)
        print_id=1
        ;;
      -e|--transient|-w|--wait)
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

  if [[ -n "$fd" ]]
  then
    # The first chunk carries the metadata and the title; d=0 marks
    # that buttons or a body follow, and the last chunk completes the
    # notification (d defaults to 1).
    local more=""
    if [[ -n "$body" || "${#buttons[@]}" -gt 0 ]]
    then
      more=":d=0"
    fi
    local meta
    meta="i=${wire_id}${more}:e=1:u=${urgency}:f=$(b64 "$app_name")"
    if [[ "$expire_time" -ge 0 ]]
    then
      meta+=":w=${expire_time}"
    fi
    if [[ -n "$icon" && "$icon" != */* ]]
    then
      meta+=":n=$(b64 "$icon")"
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

    local seq
    seq=$'\e]99;'"${meta}"';'"$(b64 "$summary")"$'\e\\'
    if [[ "${#buttons[@]}" -gt 0 ]]
    then
      # Buttons are separated by U+2028 (LINE SEPARATOR).
      local joined="" button sep=$'\xe2\x80\xa8'
      for button in "${buttons[@]}"
      do
        joined+="${joined:+$sep}${button}"
      done
      local chunk_more=":d=0"
      if [[ -z "$body" ]]
      then
        chunk_more=""
      fi
      seq+=$'\e]99;'"i=${wire_id}${chunk_more}:e=1:p=buttons;$(b64 "$joined")"$'\e\\'
    fi
    if [[ -n "$body" ]]
    then
      seq+=$'\e]99;'"i=${wire_id}:e=1:p=body;$(b64 "$body")"$'\e\\'
    fi

    if is_tmux_pane "$dev"
    then
      seq="$(tmux_wrap "$seq")"
    fi
    printf '%s' "$seq" >&"$fd" || true
  fi

  if [[ "$print_id" -eq 1 ]]
  then
    printf '%s\n' "$id"
  fi
  return 0
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
