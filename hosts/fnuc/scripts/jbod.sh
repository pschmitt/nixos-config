# shellcheck shell=bash
# Manage the on-demand USB JBOD: md RAID5 -> LUKS -> LVM VG -> btrfs volumes
# below /mnt/jbod (see hosts/fnuc/jbod.nix).

MD_DEV=/dev/md/jbod
CRYPT_UNIT=systemd-cryptsetup@jbod.service
MAPPER_DEV=/dev/mapper/jbod
VG=data
MOUNT_BASE=/mnt/jbod

# Colors only on a terminal, and never with NO_COLOR set (no-color.org).
# Separate sets for stdout and stderr, so that redirecting one of them does
# not leak escape codes into a file or pipe.
use_color() {
  [[ -t "$1" && -z "${NO_COLOR:-}" && "${TERM:-dumb}" != "dumb" ]]
}

RST='' BOLD='' DIM='' RED='' GREEN='' YELLOW='' BLUE='' CYAN=''
if use_color 1
then
  RST=$'\e[0m' BOLD=$'\e[1m' DIM=$'\e[2m' RED=$'\e[31m' GREEN=$'\e[32m'
  YELLOW=$'\e[33m' BLUE=$'\e[34m' CYAN=$'\e[36m'
fi

ERST='' EBOLD='' ERED='' ECYAN=''
if use_color 2
then
  ERST=$'\e[0m' EBOLD=$'\e[1m' ERED=$'\e[31m' ECYAN=$'\e[36m'
fi

# Progress and errors go to stderr, results to stdout.
info() {
  printf '%s::%s %s\n' "${ECYAN}${EBOLD}" "$ERST" "$*" >&2
}

err() {
  printf '%sERROR:%s %s\n' "${ERED}${EBOLD}" "$ERST" "$*" >&2
}

ok() {
  printf '%s✔%s %s\n' "${GREEN}${BOLD}" "$RST" "$*"
}

header() {
  printf '%s%s%s\n' "${BLUE}${BOLD}" "$*" "$RST"
}

# Print a "label value" line with the value colored by its meaning.
kv() {
  local label="$1"
  local value="$2"
  local color="$3"

  printf '  %-12s %s%s%s\n' "$label" "$color" "$value" "$RST"
}

usage() {
  cat <<EOF
${BOLD}Usage:${RST} $(basename "$0") COMMAND

${BOLD}Commands:${RST}
  ${CYAN}status${RST}         Show the state of every layer (default)
  ${CYAN}attach${RST}         Assemble the array and unlock LUKS (no mounting)
  ${CYAN}mount${RST}          Attach and mount all volumes
  ${CYAN}unmount${RST}        Unmount all volumes (automounts keep waiting)
  ${CYAN}detach${RST}         Unmount, deactivate LVM, close LUKS, stop the array and
                 spin the disks down: safe to power off the enclosure
  ${CYAN}remote${RST}         SSH forced command: run the status or detach named in
                 SSH_ORIGINAL_COMMAND, nothing else (Home Assistant)
  ${CYAN}-h, --help${RST}     Show this help

Set NO_COLOR to disable colors.
EOF
}

as_root() {
  if [[ "$EUID" -ne 0 ]]
  then
    exec sudo "$0" "$@"
  fi
}

mount_units() {
  local dir

  for dir in "$MOUNT_BASE"/*
  do
    [[ -d "$dir" ]] || continue
    systemd-escape --path --suffix=mount "$dir"
  done
}

automount_units() {
  local unit

  while read -r unit
  do
    printf '%s\n' "${unit%.mount}.automount"
  done < <(mount_units)
}

array_present() {
  [[ -e "$MD_DEV" ]]
}

members() {
  local md
  local part

  md="$(basename "$(readlink -f "$MD_DEV")")"

  for part in /sys/block/"$md"/slaves/*
  do
    [[ -e "$part" ]] || continue
    lsblk --noheadings --nodeps --output PKNAME "/dev/$(basename "$part")"
  done
}

assemble() {
  if array_present
  then
    return 0
  fi

  info 'Assembling the array...'

  # Normally udev assembles the array when the disks appear; this covers
  # disks that were present before the array was configured. The ARRAY line
  # in mdadm.conf names it.
  if ! mdadm --assemble "$MD_DEV" >&2
  then
    err 'Could not assemble the array: is the JBOD powered on?'
    return 1
  fi
}

cmd_attach() {
  assemble || return 1

  if [[ ! -e "$MAPPER_DEV" ]]
  then
    info 'Unlocking LUKS...'
    systemctl start "$CRYPT_UNIT" || return 1
  fi

  udevadm settle --timeout=30
  info "Activating LVM volume group ${VG}..."
  vgchange --activate y "$VG" >&2 || return 1
}

cmd_mount() {
  local unit
  local failed=0

  cmd_attach || return 1

  while read -r unit
  do
    systemctl start "$unit" || failed=1
  done < <(mount_units)

  cmd_status
  return "$failed"
}

cmd_unmount() {
  local unit

  while read -r unit
  do
    if systemctl is-active --quiet "$unit"
    then
      systemctl stop "$unit" || return 1
    fi
  done < <(mount_units)
}

cmd_detach() {
  local unit
  local disk
  local -a disks=()

  if ! array_present
  then
    ok 'Array is not assembled, nothing to detach.'
    return 0
  fi

  mapfile -t disks < <(members)

  # Stop the automounts so that nothing remounts while tearing down.
  while read -r unit
  do
    systemctl stop "$unit" || true
  done < <(automount_units)

  info 'Unmounting volumes...'
  cmd_unmount || {
    err 'Could not unmount all volumes (busy?). Aborting.'
    restart_automounts
    return 1
  }

  info "Deactivating LVM volume group ${VG}..."
  vgchange --activate n "$VG" >&2 || {
    err "Could not deactivate ${VG}. Aborting."
    restart_automounts
    return 1
  }

  info 'Locking LUKS...'
  systemctl stop "$CRYPT_UNIT" || {
    err 'Could not close LUKS. Aborting.'
    restart_automounts
    return 1
  }

  info 'Stopping the array...'
  mdadm --stop "$MD_DEV" >&2 || {
    err 'Could not stop the array. Aborting.'
    restart_automounts
    return 1
  }
  sync

  info 'Spinning the disks down...'

  for disk in "${disks[@]}"
  do
    hdparm -y "/dev/$disk" >/dev/null 2>&1 || true
  done

  restart_automounts
  ok "Detached: it is safe to power off the JBOD."
}

restart_automounts() {
  local unit

  while read -r unit
  do
    systemctl start "$unit" || true
  done < <(automount_units)
}

array_state_color() {
  case "$1" in
    clean|active) printf '%s' "$GREEN" ;;
    *degraded*|*recovering*|*resyncing*|*reshaping*|*checking*)
      printf '%s' "$YELLOW" ;;
    *) printf '%s' "$RED" ;;
  esac
}

cmd_status() {
  local unit
  local name
  local state
  local detail
  local raid
  local active

  header 'Array'
  if array_present
  then
    detail="$(mdadm --detail "$MD_DEV")"
    state="$(awk -F' : ' '/^ *State :/ { sub(/ +$/, "", $2); print $2 }' <<< "$detail")"
    raid="$(awk -F' : ' '/^ *Raid Devices :/ { print $2 }' <<< "$detail")"
    active="$(awk -F' : ' '/^ *Active Devices :/ { print $2 }' <<< "$detail")"

    kv state "$state" "$(array_state_color "$state")"
    if [[ "$active" == "$raid" ]]
    then
      kv devices "${active}/${raid} active" "$GREEN"
    else
      kv devices "${active}/${raid} active" "${RED}${BOLD}"
    fi
  else
    kv state 'not assembled' "$DIM"
  fi

  header 'LUKS'
  if [[ -e "$MAPPER_DEV" ]]
  then
    kv state "unlocked ${DIM}(${MAPPER_DEV})" "$GREEN"
  else
    kv state locked "$DIM"
  fi

  header 'Volumes'
  while read -r unit
  do
    name="${unit%.mount}"
    name="${name#mnt-jbod-}"
    # is-active exits non-zero for anything but active.
    state="$(systemctl is-active "$unit" || true)"

    case "$state" in
      active) kv "$name" mounted "$GREEN" ;;
      inactive) kv "$name" 'not mounted' "$DIM" ;;
      activating|deactivating|reloading) kv "$name" "$state" "$YELLOW" ;;
      *) kv "$name" "$state" "${RED}${BOLD}" ;;
    esac
  done < <(mount_units)
}

main() {
  local cmd="${1:-status}"

  case "$cmd" in
    -h|--help|help)
      usage
      return 0
      ;;
    status|attach|mount|unmount|detach)
      as_root "$@"
      "cmd_$cmd"
      ;;
    remote)
      # Forced command of the SSH keys in services.jbod.remoteAuthorizedKeys:
      # only the read-only status and the safe teardown are allowed.
      case "${SSH_ORIGINAL_COMMAND:-}" in
        status|detach)
          as_root "$@"
          "cmd_${SSH_ORIGINAL_COMMAND}"
          ;;
        *)
          err "Not allowed over SSH: ${SSH_ORIGINAL_COMMAND:-<none>} (status or detach)"
          return 2
          ;;
      esac
      ;;
    *)
      err "Unknown command: ${cmd}"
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
