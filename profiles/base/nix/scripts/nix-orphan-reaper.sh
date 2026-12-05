#!/usr/bin/env bash
# Kill nix-daemon workers whose client is gone.
#
# A nix-daemon worker is titled "nix-daemon <client pid>". It normally exits
# when its client hangs up, but a worker stuck on a lock never notices, and
# with KillMode=process it also survives daemon restarts as an orphan. It
# keeps holding store path locks, so every later build that needs one of
# those paths waits forever. A worker whose client no longer exists has
# nobody to report to, so killing it (and its children) loses nothing.

usage() {
  cat <<EOF
Usage: $(basename "$0") [--min-age SECONDS] [--grace SECONDS] [--dry-run]

Kill nix-daemon workers (and their children) whose client process is gone.

  --min-age SECONDS  Only consider workers older than this (default: 1800)
  --grace SECONDS    Wait this long after SIGTERM before SIGKILL (default: 30)
  --dry-run          Report candidates without killing them
EOF
}

proc_age() {
  ps -o etimes= -p "$1" 2>/dev/null | tr -d ' '
}

proc_ppid() {
  ps -o ppid= -p "$1" 2>/dev/null | tr -d ' '
}

# Print the client pid if $1 is a worker ("nix-daemon <digits>").
worker_client() {
  local cmdline

  # The process may exit between listing and reading.
  cmdline=$({ tr '\0' ' ' < "/proc/$1/cmdline"; } 2>/dev/null) || return 1

  if [[ "$cmdline" =~ ^nix-daemon\ ([0-9]+)\ *$ ]]
  then
    printf '%s\n' "${BASH_REMATCH[1]}"
    return 0
  fi

  return 1
}

descendants() {
  local child

  for child in $(pgrep -P "$1")
  do
    descendants "$child"
    printf '%s\n' "$child"
  done
}

is_candidate() {
  local pid="$1"
  local min_age="$2"
  local client
  local age
  local ppid

  client=$(worker_client "$pid") || return 1

  # The client is still there: the worker may be doing useful work.
  if [[ -d "/proc/$client" ]]
  then
    return 1
  fi

  age=$(proc_age "$pid")
  if [[ -z "$age" ]] || (( age < min_age ))
  then
    return 1
  fi

  # A child of another worker goes down with its parent's process tree.
  ppid=$(proc_ppid "$pid")
  if [[ -n "$ppid" ]] && [[ "$ppid" != 1 ]] && worker_client "$ppid" >/dev/null
  then
    return 1
  fi

  return 0
}

reap() {
  local pid="$1"
  local grace="$2"
  local -a tree
  local waited=0

  mapfile -t tree < <(descendants "$pid")
  tree+=("$pid")

  kill -TERM "${tree[@]}" 2>/dev/null

  while (( waited < grace ))
  do
    if ! kill -0 "${tree[@]}" 2>/dev/null
    then
      return 0
    fi
    sleep 1
    waited=$((waited + 1))
  done

  printf 'Worker %s ignored SIGTERM, sending SIGKILL\n' "$pid"
  kill -KILL "${tree[@]}" 2>/dev/null
  return 0
}

main() {
  local min_age=1800
  local grace=30
  local dry_run
  local pid
  local client
  local found=0

  while [[ -n "${1:-}" ]]
  do
    case "$1" in
      -h|--help)
        usage
        return 0
        ;;
      --min-age)
        min_age="${2:?--min-age needs a value}"
        shift 2
        ;;
      --grace)
        grace="${2:?--grace needs a value}"
        shift 2
        ;;
      --dry-run)
        dry_run=1
        shift
        ;;
      *)
        printf 'Unknown argument: %s\n' "$1" >&2
        usage >&2
        return 2
        ;;
    esac
  done

  for pid in $(pgrep -x nix-daemon)
  do
    if ! is_candidate "$pid" "$min_age"
    then
      continue
    fi

    client=$(worker_client "$pid")
    found=$((found + 1))
    printf 'Orphaned nix-daemon worker %s (client %s gone, parent %s, age %ss)\n' \
      "$pid" "$client" "$(proc_ppid "$pid")" "$(proc_age "$pid")"

    if [[ -z "${dry_run:-}" ]]
    then
      reap "$pid" "$grace"
    fi
  done

  if (( found == 0 ))
  then
    printf 'No orphaned nix-daemon workers\n'
  fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
