#!/usr/bin/env bash
# sudo for the Nix guest, on top of the guest su (the device's root su).
#
# By default the command runs as root inside the guest: su starts the
# runtime's session.sh (the launcher, no daemon) as root, so Nix store
# programs work and the Android file system stays reachable. With -A or -u
# the command runs on the native Android side instead (Android's sh and
# PATH), as root or as another Android user.

usage() {
  cat <<EOF
Usage: $(basename "$0") [-A] [-u USER] [--] COMMAND [ARG...]
       $(basename "$0") -i|-s [-A] [-u USER]

Run a command as root through the device's su: in the Nix guest by
default, on the Android side with -A.

  -A, --android    Run on the Android side, outside the guest
  -u, --user USER  Run as Android user USER (implies -A)
  -i, --login      Start an interactive root shell
  -s, --shell      Same as -i
  -h, --help       Show this help

Files written as root in the guest belong to root afterwards, and the app's
user can no longer change them: avoid sudo nix, and sudo on files in HOME.
EOF
}

# Where the app keeps the guest runtime, on the Android side. The variable is
# set in the app's native environment, which su keeps.
# shellcheck disable=SC2016 # expands in Android's sh as root
RUNTIME_DIR='${TERMUX_APP__DATA_DIR:-/data/data/dev.pschmitt.termux}/files/home/.local/share/termuxpp-nix'

quote() {
  local quoted
  printf -v quoted '%q ' "$@"
  echo "$quoted"
}

run_android() {
  local user="$1"
  shift
  local su_args=()
  if [[ -n "$user" ]]
  then
    su_args+=("$user")
  fi

  if [[ $# -eq 0 ]]
  then
    # shellcheck disable=SC2117 # an interactive shell is the point here
    su "${su_args[@]}"
    return
  fi
  # su -c takes one shell command line: quote each argument for Android's sh.
  su "${su_args[@]}" -c "$(quote "$@")"
}

run_guest() {
  local guest_cmd
  if [[ $# -eq 0 ]]
  then
    guest_cmd=(bash -l)
  else
    # Start in the caller's directory, like sudo does.
    # shellcheck disable=SC2016 # expands in the guest's bash
    guest_cmd=(
      bash -c 'cd -- "$1" 2>/dev/null; shift; exec "$@"'
      sudo "$PWD" "$@"
    )
  fi
  su -c "${RUNTIME_DIR}/session.sh -- $(quote "${guest_cmd[@]}")"
}

main() {
  local android=""
  local user=""
  local shell=""

  while [[ $# -gt 0 ]]
  do
    case "$1" in
      -h|--help)
        usage
        return 0
        ;;
      -A|--android)
        android=1
        shift
        ;;
      -u|--user)
        if [[ $# -lt 2 ]]
        then
          usage >&2
          return 2
        fi
        user="$2"
        android=1
        shift 2
        ;;
      -i|--login|-s|--shell)
        shell=1
        shift
        ;;
      --)
        shift
        break
        ;;
      -*)
        echo "$(basename "$0"): unsupported option: $1" >&2
        usage >&2
        return 2
        ;;
      *)
        break
        ;;
    esac
  done

  if [[ $# -eq 0 && -z "$shell" ]]
  then
    usage >&2
    return 2
  fi

  if [[ -n "$android" ]]
  then
    run_android "$user" "$@"
  else
    run_guest "$@"
  fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
