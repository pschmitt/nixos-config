#!/usr/bin/env bash

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS] TITLE [BODY]

notify-send stand-in for headless hosts: renders the notification as
OSC 99 terminal escape sequences so the outer terminal (e.g. kitty)
displays it. Inside tmux the sequence is wrapped in a DCS
passthrough, so it still reaches the outer terminal.

Options (mirroring libnotify's notify-send):
  -a, --app-name=NAME        Name of the application generating the
                               notification (default: notify-send)
  -u, --urgency=LEVEL        low, normal, critical
  -c, --category=NAME        Category of the notification
  -i, --icon=NAME            Path to an icon file or stock icon name
  -t, --expire-time=MS       Timeout in milliseconds; 0 = never expire
  -r, --replace=ID           Replaces the notification with the given ID
  -h, --help                 Show this help
      --print-id             Print the notification's ID instead of
                               sending it, when no id is given
      --hint=TYPE:KEY:VALUE  Add a hint. TYPE is one of: string,
                               int32, uint32, double, byte,
                               boolean, string-array
      --action=KEY:LABEL     Add an action with the given key and label
      --version              Print version information

OSC 99 mapping (per the terminal-desktop-notifications proposal):
  - urgency    -> u=1|2|3 (low, normal, critical)
  - id         -> i=<id>; --replace reuses it, --print-id allocates one
  - timeout    -> d=<seconds> (omitted when expire-time is 0)
  - actions    -> p=a payloads, one per --action (labels only; the
                  terminal cannot invoke shell callbacks)
  - hint x-canonical-private-synchronous -> c=<value> (groups updates)
  - hint x-dnd -> d=0 (sticky) when true
  - hint image-path / image-data -> ignored (no image payloads)
  - hint value -> v=<percent>
  - hint resident -> r=1 when true
  - hint transient -> omitted when true (terminals expire anyway)
  - hint category, sound-name, desktop-entry, urgency -> folded into
    the source line or ignored where OSC 99 has no field

All other options and hints are accepted and ignored so callers
written against libnotify keep working. With no BODY, the title is
used as the message. Exit status: 0 on success, 2 on usage errors.
EOF
}

die() {
  printf '%s\n' "$*" >&2
  return 2
}

# Strip ESC and control characters: they would corrupt the sequence
# (and, inside tmux, break the DCS passthrough framing).
sanitize() {
  printf '%s' "${1//$'\e'/}" | tr -d '\000-\010\013-\037\177'
}

# Allocate a notification id, persisting a monotonic counter under
# XDG_RUNTIME_DIR (falling back to XDG_CACHE_HOME, then $HOME).
next_id() {
  local dir state current
  dir="${XDG_RUNTIME_DIR:-${XDG_CACHE_HOME:-$HOME}/cache}/notify-send-osc"
  mkdir -p "$dir" 2>/dev/null || true
  state="$dir/next-id"
  current="$(cat "$state" 2>/dev/null || printf '1')"
  current="${current//[!0-9]/}"
  if [[ -z "$current" ]]
  then
    current="1"
  fi
  printf '%s\n' "$current"
  printf '%s' "$(( current + 1 ))" >"$state" 2>/dev/null || true
}

# Emit one OSC 99 notification. Arguments: id, urgency (1-3),
# duration (seconds, empty = terminal default), group, resident (1
# or empty), percent (empty = none), source, body, action labels as
# remaining arguments. The sequence goes to stderr, which main only
# calls when stderr is a terminal; callers capturing output would
# otherwise receive escape sequences.
emit_notification() {
  local id="$1"
  local urgency="$2"
  local duration="$3"
  local group="$4"
  local resident="$5"
  local percent="$6"
  local source="$7"
  local body="$8"
  shift 8
  local seq="" params="" action

  source="$(sanitize "$source")"
  body="$(sanitize "$body")"

  params="i=${id}:u=${urgency}"
  if [[ -n "$duration" ]]
  then
    params+=":d=${duration}"
  fi
  if [[ -n "$group" ]]
  then
    params+=":c=$(sanitize "$group")"
  fi
  if [[ -n "$percent" ]]
  then
    params+=":v=${percent}"
  fi
  if [[ -n "$resident" ]]
  then
    params+=":r=1"
  fi

  seq=$'\e]99;'${params}':p=s;'${source}$'\a'
  seq+=$'\e]99;'${params}':p=b;'${body}$'\a'
  for action in "$@"
  do
    action="$(sanitize "$action")"
    seq+=$'\e]99;'${params}':p=a;'${action}$'\a'
  done

  if [[ -n "${TMUX:-}" ]]
  then
    # DCS passthrough: ESC P tmux ; payload with every ESC doubled.
    local esc=$'\e'
    local st=$'\e\\'
    printf '%sPtmux;%s%s' "$esc" "${seq//$esc/$esc$esc}" "$st"
  else
    printf '%s' "$seq"
  fi
}

# Parse --hint=TYPE:KEY:VALUE into the hint_* globals declared in
# main. Unsupported types and keys are accepted and ignored.
parse_hint() {
  local spec="$1"
  local type="${spec%%:*}"
  local rest="${spec#*:}"
  local key value

  if [[ "$rest" == "$spec" ]]
  then
    # No colon at all: nothing we can do with this.
    return 0
  fi

  key="${rest%%:*}"
  value="${rest#*:}"
  if [[ "$value" == "$rest" ]]
  then
    # TYPE:KEY form without a value: ignore.
    return 0
  fi

  case "$type" in
    string)
      case "$key" in
        x-canonical-private-synchronous)
          hint_group="$value"
          ;;
      esac
      ;;
    int32|uint32|double|byte)
      case "$key" in
        value)
          if [[ "$value" =~ ^[0-9]+(\.[0-9]+)?$ ]]
          then
            hint_percent="${value%%.*}"
          fi
          ;;
      esac
      ;;
    boolean)
      case "$key" in
        resident)
          case "$value" in
            true|1|yes) hint_resident="1" ;;
          esac
          ;;
        x-dnd)
          case "$value" in
            true|1|yes) hint_sticky="1" ;;
          esac
          ;;
      esac
      ;;
    *)
      ;;
  esac
}

main() {
  local app_name="notify-send"
  local urgency_name="normal"
  local urgency="2"
  local category=""
  local expire_time="-1"
  local replace_id=""
  local print_id=0
  local version=0
  local hint_group=""
  local hint_sticky=""
  local hint_resident=""
  local hint_percent=""
  local actions=()
  local title=""
  local body=""
  local id
  local duration=""

  while [[ -n "${1:-}" ]]
  do
    case "$1" in
      -h|--help)
        usage
        return 0
        ;;
      --version)
        version=1
        ;;
      -a|--app-name)
        if [[ -z "${2:-}" ]]
        then
          die "Option $1 requires an argument"
          return 2
        fi
        app_name="$2"
        shift
        ;;
      --app-name=*)
        app_name="${1#*=}"
        ;;
      -u|--urgency)
        if [[ -z "${2:-}" ]]
        then
          die "Option $1 requires an argument"
          return 2
        fi
        urgency_name="$2"
        shift
        ;;
      --urgency=*)
        urgency_name="${1#*=}"
        ;;
      -c|--category)
        if [[ -z "${2:-}" ]]
        then
          die "Option $1 requires an argument"
          return 2
        fi
        category="$2"
        shift
        ;;
      --category=*)
        category="${1#*=}"
        ;;
      -i|--icon)
        # Accepted and ignored: OSC 99 has no icon field.
        if [[ -z "${2:-}" ]]
        then
          die "Option $1 requires an argument"
          return 2
        fi
        shift
        ;;
      --icon=*)
        ;;
      -t|--expire-time)
        if [[ -z "${2:-}" ]]
        then
          die "Option $1 requires an argument"
          return 2
        fi
        expire_time="$2"
        shift
        ;;
      --expire-time=*)
        expire_time="${1#*=}"
        ;;
      -r|--replace)
        if [[ -z "${2:-}" ]]
        then
          die "Option $1 requires an argument"
          return 2
        fi
        replace_id="$2"
        shift
        ;;
      --replace=*)
        replace_id="${1#*=}"
        ;;
      --print-id)
        print_id=1
        ;;
      --hint)
        if [[ -z "${2:-}" ]]
        then
          die "Option $1 requires an argument"
          return 2
        fi
        parse_hint "$2"
        shift
        ;;
      --hint=*)
        parse_hint "${1#*=}"
        ;;
      --action)
        if [[ -z "${2:-}" ]]
        then
          die "Option $1 requires an argument"
          return 2
        fi
        actions+=("${2#*:}")
        shift
        ;;
      --action=*)
        actions+=("${1#*:}")
        ;;
      --)
        shift
        break
        ;;
      -*)
        printf 'notify-send-osc: ignoring unsupported option %s\n' "$1" >&2
        ;;
      *)
        break
        ;;
    esac
    shift || true
  done

  if [[ "$version" -eq 1 ]]
  then
    printf '%s 1.0 (OSC 99 shim)\n' "$(basename "$0")"
    return 0
  fi

  if [[ -n "${1:-}" ]]
  then
    title="$1"
    shift
  fi

  if [[ -n "${1:-}" ]]
  then
    body="$1"
    shift
  fi

  if [[ -z "$title" ]]
  then
    printf 'Missing TITLE\n' >&2
    usage >&2
    return 2
  fi

  if [[ -n "${1:-}" ]]
  then
    printf 'Unexpected extra argument: %s\n' "$1" >&2
    usage >&2
    return 2
  fi

  case "$urgency_name" in
    low) urgency="1" ;;
    normal) urgency="2" ;;
    critical) urgency="3" ;;
    *)
      printf 'Invalid urgency: %s\n' "$urgency_name" >&2
      return 2
      ;;
  esac

  if [[ -n "$replace_id" ]]
  then
    id="$replace_id"
  else
    id="$(next_id)"
  fi

  if [[ "$print_id" -eq 1 ]]
  then
    printf '%s\n' "$id"
    return 0
  fi

  if [[ "$expire_time" =~ ^[0-9]+$ ]]
  then
    if [[ "$expire_time" -ne 0 ]]
    then
      duration="$(( expire_time / 1000 ))"
      if [[ "$duration" -eq 0 ]]
      then
        duration="1"
      fi
    fi
  fi

  if [[ -n "$hint_sticky" ]]
  then
    duration="0"
  fi

  if [[ -t 2 ]]
  then
    local source="${app_name}: ${title}"
    if [[ -n "$category" ]]
    then
      source+=" (${category})"
    fi
    emit_notification "$id" "$urgency" "$duration" "$hint_group" \
      "$hint_resident" "$hint_percent" "$source" "${body:-$title}" \
      "${actions[@]}" >&2
  fi

  return 0
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
