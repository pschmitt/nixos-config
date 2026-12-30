#!/usr/bin/env bash

# Bump one flake input of nixos-config, push it, restart nixos-upgrade on the
# given hosts and wait until each has switched. Exit codes: 0 deployed (or the
# input was already current), 1 a step failed, 2 usage, 3 timeout.

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS] INPUT HOST...

Bump INPUT in nixos-config's flake.lock, commit (signed) and push it, then
restart nixos-upgrade.service on every HOST and wait for the switch. Run it as
a background command; it prints one line per step.

Options:
  -m, --message TEXT   Commit message (default: "Update INPUT to SHORTREV").
                       Put the harness attribution lines in it.
  --unit UNIT          After the switch, check that UNIT is active and that
  --grep TEXT          TEXT occurs in the files of the package UNIT runs (the
                       store path in its ExecStart). Both or neither.
  --user               UNIT is a user service (systemctl --user) of the user
                       the script runs as, or logs in as over SSH
  --repo DIR           nixos-config checkout (default: \$NIXOS_CONFIG or
                       ~/devel/private/pschmitt/nixos-config.git)
  --timeout SECONDS    Give up waiting for a host after this long (default: 3600)
  --prebuild           Build the hosts' systems on an rworker and push them to
                       the S3 cache first (prebuild.sh), so that the hosts only
                       download and switch. For inputs that compile something;
                       x86_64 hosts. When it fails, the hosts build themselves
  --no-deploy          Only bump, commit and push (and prebuild)
  -h, --help           Show this help

The Concord claim for each host (deploy:<host>) stays with the caller.
EOF
}

log() {
  printf '%s %s\n' "$(date +%H:%M:%S)" "$*"
}

# Run a command on HOST: locally on this machine, over SSH elsewhere (never
# SSH to yourself).
on_host() {
  local host="$1"
  shift
  if [[ "$host" == "$(hostname)" ]]
  then
    bash -c "$*"
  else
    ssh -o BatchMode=yes "$host" "$*"
  fi
}

locked_rev() {
  jq -r --arg input "$1" '.nodes[$input].locked.rev // empty' flake.lock
}

bump() {
  local input="$1" message="$2" old new

  if [[ -n "$(git status --porcelain -- flake.lock)" ]]
  then
    printf 'flake.lock has uncommitted changes (someone else'"'"'s?); not touching it\n' >&2
    return 1
  fi
  git pull --rebase --autostash -q || return 1

  old="$(locked_rev "$input")"
  if [[ -z "$old" ]]
  then
    printf 'No input %s in flake.lock\n' "$input" >&2
    return 1
  fi
  nix flake update "$input" >/dev/null 2>&1 || {
    printf 'nix flake update %s failed\n' "$input" >&2
    return 1
  }
  new="$(locked_rev "$input")"
  if [[ "$old" == "$new" ]]
  then
    log "$input is already at ${new:0:7}; nothing to commit"
    return 0
  fi

  if [[ -z "$message" ]]
  then
    message="Update ${input} to ${new:0:7}"
  fi
  # A failed commit (an expired GPG key, a hook) must not leave the bump in the shared
  # checkout, where the next agent's commit would pick it up.
  if ! git commit -q -S -m "$message" -- flake.lock
  then
    git checkout -q -- flake.lock
    printf 'Commit failed (GPG key locked? run gpg::auto-unlock); flake.lock restored\n' >&2
    return 1
  fi
  git push -q || {
    git pull --rebase -q || return 1
    git push -q || return 1
  }
  log "bumped $input ${old:0:7} -> ${new:0:7} in $(git rev-parse --short HEAD), pushed"
}

# Restart the upgrade and wait for it to leave "activating" (the oneshot stays
# activating for the whole upgrade).
upgrade() {
  local host="$1" timeout="$2" before after started state since result

  before="$(on_host "$host" 'readlink -f /run/current-system')" || {
    printf '%s: unreachable\n' "$host" >&2
    return 1
  }
  started="$(date +%s)"
  # The host's clock, for the journal: only this run's lines count.
  since="$(on_host "$host" 'date +%s')"
  on_host "$host" 'sudo -n systemctl restart --no-block nixos-upgrade.service' || return 1
  log "$host: upgrade started"

  sleep 5
  while :
  do
    state="$(on_host "$host" 'systemctl show -P ActiveState nixos-upgrade.service')"
    if [[ "$state" != activating ]]
    then
      break
    fi
    if (( $(date +%s) - started > timeout ))
    then
      printf '%s: still upgrading after %ss; last line: %s\n' "$host" "$timeout" \
        "$(on_host "$host" 'journalctl -u nixos-upgrade -n 1 --no-pager -o cat')" >&2
      return 3
    fi
    sleep 15
  done

  # Judge this run only by its own journal lines and the unit's result. The
  # journal tail is not enough: a run that was stopped early (a reboot, on
  # 2026-12-04 gk4) logs only a few lines, so the tail still held the previous
  # run's "Finished NixOS Upgrade" and the killed upgrade passed as "system
  # unchanged". InvocationID is no help: a successful oneshot is unloaded
  # afterwards and reports an empty one. A failed run stays loaded, so a
  # Result other than success is real.
  result="$(on_host "$host" 'systemctl show -P Result nixos-upgrade.service')"
  if [[ "$result" != success ]] ||
    ! on_host "$host" "journalctl -u nixos-upgrade --since @${since} --no-pager -o cat" | grep -q 'Finished NixOS Upgrade'
  then
    printf '%s: upgrade did not finish (result: %s):\n' "$host" "$result" >&2
    on_host "$host" "journalctl -u nixos-upgrade --since @${since} -n 15 --no-pager -o cat" >&2
    return 1
  fi
  after="$(on_host "$host" 'readlink -f /run/current-system')"
  if [[ "$before" == "$after" ]]
  then
    log "$host: finished, system unchanged (${after##*/})"
  else
    log "$host: switched to ${after##*/}"
  fi
  # A reboot is pending when the kernel or systemd differs from the booted system.
  # The upgrade log's "Reboot is advised" also appears when only the initrd was
  # rebuilt, which the running system does not use (2026-12-01, rofl-13/14/16).
  local pending
  # shellcheck disable=SC2016 # expands on the remote host
  pending="$(on_host "$host" 'for p in kernel systemd; do [ "$(readlink -f /run/booted-system/$p)" = "$(readlink -f /run/current-system/$p)" ] || printf "%s " "$p"; done')"
  if [[ -n "$pending" ]]
  then
    log "$host: reboot pending (${pending% } changed since boot); do not reboot unasked"
  fi
}

# The new version is really running: UNIT is active and its package contains TEXT.
# A wrapProgram wrapper can keep the program in a referenced package of the same
# name (NAME-unwrapped-VERSION), so those references are searched too.
verify() {
  local host="$1" unit="$2" text="$3" sc="$4" check

  # shellcheck disable=SC2016  # expanded on the host
  check='p=$('"$sc"' show -P ExecStart '"$unit"' | grep -o "/nix/store/[^ ;]*" | head -1)
    [ -n "$p" ] || exit 4
    '"$sc"' is-active --quiet '"$unit"' || exit 5
    root=${p#/nix/store/}
    pkg=/nix/store/${root%%/*}
    text='"$(printf '%q' "$text")"'
    grep -rqF -- "$text" "$pkg" && exit 0
    name=${pkg#/nix/store/*-}
    name=${name%%-[0-9]*}
    for ref in $(nix-store -q --references "$pkg")
    do
      case ${ref#/nix/store/*-} in
        "$name"-*)
          grep -rqF -- "$text" "$ref" && exit 0
          ;;
      esac
    done
    exit 6'
  on_host "$host" "$check"
  case "$?" in
    0)
      log "$host: $unit is active and runs the new version"
      ;;
    4)
      printf '%s: %s has no store path in ExecStart\n' "$host" "$unit" >&2
      return 1
      ;;
    5)
      printf '%s: %s is not active\n' "$host" "$unit" >&2
      return 1
      ;;
    *)
      printf '%s: %s does not contain %s; the old version may still run\n' "$host" "$unit" "$text" >&2
      return 1
      ;;
  esac
}

main() {
  local message="" unit="" text="" timeout=3600 deploy=1 prebuild="" sc=systemctl repo
  repo="${NIXOS_CONFIG:-$HOME/devel/private/pschmitt/nixos-config.git}"

  while [[ -n "${1:-}" ]]
  do
    case "$1" in
      -h|--help)
        usage
        return 0
        ;;
      -m|--message)
        message="${2:?}"
        shift 2
        ;;
      --unit)
        unit="${2:?}"
        shift 2
        ;;
      --grep)
        text="${2:?}"
        shift 2
        ;;
      --user)
        sc="systemctl --user"
        shift
        ;;
      --repo)
        repo="${2:?}"
        shift 2
        ;;
      --timeout)
        timeout="${2:?}"
        shift 2
        ;;
      --prebuild)
        prebuild=1
        shift
        ;;
      --no-deploy)
        deploy=
        shift
        ;;
      -*)
        printf 'Unknown option %s\n' "$1" >&2
        usage >&2
        return 2
        ;;
      *)
        break
        ;;
    esac
  done

  local input="${1:-}"
  shift || true
  if [[ -z "$input" ]] || { [[ -n "$deploy" ]] && [[ "$#" -eq 0 ]]; }
  then
    usage >&2
    return 2
  fi
  if [[ -n "$unit" && -z "$text" ]] || [[ -z "$unit" && -n "$text" ]]
  then
    printf -- '--unit and --grep go together\n' >&2
    return 2
  fi

  cd "$repo" || return 1
  bump "$input" "$message" || return 1
  if [[ -n "$prebuild" && "$#" -gt 0 ]]
  then
    "$(dirname "${BASH_SOURCE[0]}")/prebuild.sh" --repo "$repo" --rev HEAD "$@" ||
      log "not prebuilt; going on"
  fi
  if [[ -z "$deploy" ]]
  then
    return 0
  fi

  local host rc=0
  for host in "$@"
  do
    upgrade "$host" "$timeout" || {
      rc=$?
      continue
    }
    if [[ -n "$unit" ]]
    then
      verify "$host" "$unit" "$text" "$sc" || rc=1
    fi
  done
  return "$rc"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
