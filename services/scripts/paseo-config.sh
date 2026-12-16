#!/usr/bin/env bash

# Merge the declarative settings into Paseo's config.json. The daemon writes to
# that file too (pairing, app settings), so everything else is left alone.
main() {
  local overrides="$1"
  local mux_src="$2"
  local mux_dir="$3"
  local home="${PASEO_HOME:-${HOME}/.paseo}"
  local config="${home}/config.json"
  local tmp

  umask 077
  mkdir -p "$home"

  # Paseo bundles the plugin when it loads it, and esbuild reads every parent
  # directory: from /nix/store that takes minutes. Load a copy instead.
  rm -rf "$mux_dir"
  mkdir -p "$(dirname "$mux_dir")"
  cp -r "$mux_src" "$mux_dir"
  chmod -R u+w "$mux_dir"

  [[ -s "$config" ]] || printf '{"version":1}\n' > "$config"

  tmp="$(mktemp "${config}.XXXXXX")"
  # Plugin entries are replaced whole: Paseo refuses to start on unknown keys.
  if ! jq -s '.[0] as $live | .[1] as $nix
    | ($live * $nix) | .plugins = (($live.plugins // {}) + $nix.plugins)' \
    "$config" "$overrides" > "$tmp"
  then
    rm -f "$tmp"
    return 1
  fi

  mv "$tmp" "$config"
}

main "$@"
