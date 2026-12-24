#!/usr/bin/env bash
# Usage: nfs-exports-refresh CLIENT...
#
# Re-export the NFS shares when a client name resolves to other addresses than
# last time, or was left out because it did not resolve.

ETAB=/var/lib/nfs/etab
STATE_FILE="${RUNTIME_DIRECTORY:?}/addresses"

known_addresses() {
  [[ -r "$STATE_FILE" ]] || return 0
  awk -v client="$1" '$1 == client' "$STATE_FILE"
}

main() {
  local client addresses current="" stale=""

  for client in "$@"
  do
    addresses=$(getent ahosts "$client" | awk '{ print $1 }' | sort -u | paste -sd ' ') || addresses=""

    if [[ -z "$addresses" ]]
    then
      if [[ -n "$(known_addresses "$client")" ]]
      then
        # Re-exporting now would lock out a client that works.
        echo "$client does not resolve at the moment, keeping the exports" >&2
        return 0
      fi
      continue
    fi

    current+="$client $addresses"$'\n'
    if ! grep -qF -- "$client(" "$ETAB" 2>/dev/null ||
      [[ "$(known_addresses "$client")" != "$client $addresses" ]]
    then
      stale+=" $client"
    fi
  done

  [[ -n "$stale" ]] || return 0

  echo "Re-exporting for:$stale" >&2
  # Fails for the names that still do not resolve; the others are exported.
  exportfs -ra || true
  printf '%s' "$current" > "$STATE_FILE"
}

main "$@"

# vim: set ft=bash et ts=2 sw=2 :
