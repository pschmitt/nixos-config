# shellcheck shell=bash
# Manage the on-demand USB JBOD: md RAID5 -> LUKS -> LVM VG -> btrfs volumes
# below /mnt/jbod (see hosts/fnuc/jbod.nix).

MD_DEV=/dev/md/jbod
CRYPT_UNIT=systemd-cryptsetup@jbod.service
MAPPER_DEV=/dev/mapper/jbod
VG=data
MOUNT_BASE=/mnt/jbod

usage() {
  cat <<EOF
Usage: $(basename "$0") COMMAND

Commands:
  status         Show the state of every layer (default)
  attach         Assemble the array and unlock LUKS (no mounting)
  mount          Attach and mount all volumes
  unmount        Unmount all volumes (automounts keep waiting)
  detach         Unmount, deactivate LVM, close LUKS, stop the array and
                 spin the disks down: safe to power off the enclosure
  -h, --help     Show this help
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

  printf 'Assembling the array...\n' >&2

  # Normally udev assembles the array when the disks appear; this covers
  # disks that were present before the array was configured. The ARRAY line
  # in mdadm.conf names it.
  if ! mdadm --assemble "$MD_DEV" >&2
  then
    printf 'Could not assemble the array: is the JBOD powered on?\n' >&2
    return 1
  fi
}

cmd_attach() {
  assemble || return 1

  if [[ ! -e "$MAPPER_DEV" ]]
  then
    printf 'Unlocking LUKS...\n' >&2
    systemctl start "$CRYPT_UNIT" || return 1
  fi

  udevadm settle --timeout=30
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
    printf 'Array is not assembled, nothing to detach.\n'
    return 0
  fi

  mapfile -t disks < <(members)

  # Stop the automounts so that nothing remounts while tearing down.
  while read -r unit
  do
    systemctl stop "$unit" || true
  done < <(automount_units)

  cmd_unmount || {
    printf 'Could not unmount all volumes (busy?). Aborting.\n' >&2
    restart_automounts
    return 1
  }

  vgchange --activate n "$VG" >&2 || {
    restart_automounts
    return 1
  }
  systemctl stop "$CRYPT_UNIT" || return 1
  mdadm --stop "$MD_DEV" >&2 || return 1
  sync

  for disk in "${disks[@]}"
  do
    hdparm -y "/dev/$disk" >/dev/null 2>&1 || true
  done

  restart_automounts
  printf 'Detached: it is safe to power off the JBOD.\n'
}

restart_automounts() {
  local unit

  while read -r unit
  do
    systemctl start "$unit" || true
  done < <(automount_units)
}

cmd_status() {
  local unit

  printf '== array\n'
  if array_present
  then
    mdadm --detail "$MD_DEV" | grep -E 'State :|Active Devices|Working Devices'
  else
    printf 'not assembled\n'
  fi

  printf '== luks\n'
  if [[ -e "$MAPPER_DEV" ]]
  then
    printf 'unlocked (%s)\n' "$MAPPER_DEV"
  else
    printf 'locked\n'
  fi

  printf '== volumes\n'
  while read -r unit
  do
    printf '%-28s %s\n' "${unit%.mount}" "$(systemctl is-active "$unit")"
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
    *)
      printf 'Unknown command: %s\n' "$cmd" >&2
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
