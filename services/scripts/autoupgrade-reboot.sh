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

# Print the derivations that realising $1 would build and that Nix does not
# mark as cheaper to build locally (units, /etc, the system itself).
heavy_derivations() {
  local plan
  local -a planned
  plan=$(nix-store --realise --dry-run "$1" 2>&1) || return 1
  mapfile -t planned < <(grep -oE '/nix/store/[^[:space:]]+\.drv$' <<< "$plan" || true)
  if (( ${#planned[@]} == 0 ))
  then
    return 0
  fi
  nix derivation show "${planned[@]}" | jq -r '
    (.derivations // .)
    | to_entries[]
    | select(
        (.value.structuredAttrs.preferLocalBuild // .value.env.preferLocalBuild // "")
        | tostring
        | IN("1", "true")
        | not
      )
    | .key
    | if startswith("/") then . else "/nix/store/" + . end
  '
}

# Build the expensive part of the system of flake $1 on the remote builders.
# Local jobs are off, so this fails when no builder is available.
build_remotely() {
  local toplevel heavy
  local -a drvs
  toplevel=$(nix path-info --accept-flake-config --derivation \
    "$1#nixosConfigurations.\"$UPGRADE_HOST\".config.system.build.toplevel") || return 1
  heavy=$(heavy_derivations "$toplevel") || return 1
  if [[ -z "$heavy" ]]
  then
    echo 'Nothing expensive to build.'
    return 0
  fi
  mapfile -t drvs <<< "$heavy"
  echo "Building ${#drvs[@]} derivations on the remote builders."
  # A GitHub runner lease ends after two hours at most.
  if ! timeout 2h nix-store --realise --max-jobs 0 "${drvs[@]}" > /dev/null
  then
    echo 'Remote build failed; keeping the current system.' >&2
    return 1
  fi
}

main() {
  if [[ -n "${UPGRADE_OFFLOAD_BUILDS:-}" ]]
  then
    # Pin the revision, so that nixos-rebuild builds what was prepared here.
    local flake
    flake=$(nix flake metadata --accept-flake-config --refresh --json "$UPGRADE_FLAKE" | jq -er .url) || return 1
    build_remotely "$flake" || return 1
    # One local job for what is left: assembling the configuration.
    set -- "$@" --flake "$flake" --max-jobs 1
  fi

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
