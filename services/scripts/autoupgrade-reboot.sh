#!/usr/bin/env bash

inside_reboot_window() {
  local current_time
  if [[ -z "$REBOOT_WINDOW_LOWER" ]]
  then
    return 0
  fi
  current_time=$(date +%H:%M)
  if [[ "$REBOOT_WINDOW_LOWER" < "$REBOOT_WINDOW_UPPER" ]]
  then
    [[ "$current_time" > "$REBOOT_WINDOW_LOWER" && "$current_time" < "$REBOOT_WINDOW_UPPER" ]]
  else
    [[ "$current_time" > "$REBOOT_WINDOW_LOWER" || "$current_time" < "$REBOOT_WINDOW_UPPER" ]]
  fi
}

main() {
  nixos-rebuild boot "$@"

  # Reboot for the kernel, its modules and its parameters. Switching is enough
  # for a new systemd or initrd: the activation publishes the initrd checksum.
  local rc=0 target
  nixos-needsreboot --info systemd || rc=$?
  case "$rc" in
    0) ;;
    2)
      nixos-rebuild "$UPGRADE_OPERATION" "$@"
      return
      ;;
    *)
      echo 'Cannot tell whether a reboot is needed; not switching or rebooting.' >&2
      return 1
      ;;
  esac

  if ! inside_reboot_window
  then
    echo 'Outside of configured reboot window, skipping.'
    return
  fi

  target=$(readlink -f /nix/var/nix/profiles/system)
  "$target/luks-ssh-unlock-initrd-baseline" --prepare-only
  sleep 300
  if ! inside_reboot_window
  then
    echo 'Reboot window ended while waiting for baseline collection, skipping.'
    return
  fi
  if [[ "$(readlink -f /nix/var/nix/profiles/system)" != "$target" ]]
  then
    echo 'System generation changed while publishing the initrd baseline; not rebooting.' >&2
    return 1
  fi
  "$target/luks-ssh-unlock-initrd-baseline" --check-collected
  if [[ "$(readlink -f /nix/var/nix/profiles/system)" != "$target" ]]
  then
    echo 'System generation changed while publishing the initrd baseline; not rebooting.' >&2
    return 1
  fi
  if ! inside_reboot_window
  then
    echo 'Reboot window ended while checking baseline collection, skipping.'
    return
  fi

  shutdown -r now
}

main "$@"

# vim: set ft=sh et ts=2 sw=2 :
