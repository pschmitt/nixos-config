#!/usr/bin/env bash

# Merge the declarative settings into Paseo's config.json. The daemon writes to
# that file too (pairing, app settings), so everything else is left alone.
main() {
  local overrides="$1"
  local home="${PASEO_HOME:-${HOME}/.paseo}"
  local config="${home}/config.json"
  local tmp

  umask 077
  mkdir -p "$home"
  [[ -s "$config" ]] || printf '{"version":1}\n' > "$config"

  tmp="$(mktemp "${config}.XXXXXX")"
  if ! jq -s '.[0] * .[1]' "$config" "$overrides" > "$tmp"
  then
    rm -f "$tmp"
    return 1
  fi

  mv "$tmp" "$config"
}

main "$@"
