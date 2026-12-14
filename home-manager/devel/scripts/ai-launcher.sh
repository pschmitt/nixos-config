#!/usr/bin/env bash
# Start the agent harness with the most quota left. Usage comes from Home
# Assistant sensors; the config file (AI_LAUNCHER_CONFIG) lists the harnesses
# in tie-break order, see home-manager/devel/ai-launcher.nix.

usage() {
  cat <<EOF
Usage: $(basename "$0") [--status] [--dry-run] [--use NAME] [--] [ARGS...]

Start the agent harness with the lowest current usage (from Home Assistant)
and pass ARGS to it.

Options:
  -s, --status    show every harness's usage and exit
  -n, --dry-run   print the command that would run and exit
  -u, --use NAME  start NAME regardless of usage
  -h, --help      show this help (use "-- --help" for the harness's help)
  --              stop option parsing, pass the rest to the harness
EOF
}

ha_states() {
  local server_file token_file
  server_file="$(jq -r '.homeAssistant.serverFile' "$AI_LAUNCHER_CONFIG")"
  token_file="$(jq -r '.homeAssistant.tokenFile' "$AI_LAUNCHER_CONFIG")"

  if [[ ! -r "$server_file" || ! -r "$token_file" ]]
  then
    printf 'ai: Home Assistant credentials not readable, usage unknown\n' >&2
    printf '{}\n'
    return 0
  fi

  local server payload result
  server="$(< "$server_file")"
  payload="$(jq -c '{
    template: "{%- set ns = namespace(d={}) -%}{%- for e in ids -%}{%- set ns.d = dict(ns.d, **{e: states(e)}) -%}{%- endfor -%}{{ ns.d | to_json }}",
    variables: { ids: [.harnesses[].sensors[]] | unique }
  }' "$AI_LAUNCHER_CONFIG")"

  # The token goes in through a header file, never the command line.
  if ! result="$(
    curl --silent --fail --max-time "${AI_LAUNCHER_TIMEOUT:-3}" \
      --header @<(printf 'Authorization: Bearer %s\n' "$(< "$token_file")") \
      --header 'Content-Type: application/json' \
      --data "$payload" \
      "${server%/}/api/template"
  )" || ! jq -e 'type == "object"' <<< "$result" >/dev/null 2>&1
  then
    printf 'ai: Home Assistant unreachable, usage unknown\n' >&2
    printf '{}\n'
    return 0
  fi

  printf '%s\n' "$result"
}

# One row per installed harness: name, score (0-100, lower is better; null if
# unknown), how the score was derived and the command. Sorted best first.
ranking() {
  local states="$1"
  local name cmd
  local -a installed=()

  while IFS=$'\t' read -r name cmd
  do
    if command -v "$cmd" >/dev/null 2>&1
    then
      installed+=("$name")
    fi
  done < <(jq -r '.harnesses[] | [.name, .command[0]] | @tsv' "$AI_LAUNCHER_CONFIG")

  local installed_json
  installed_json="$(jq -cn '$ARGS.positional' --args "${installed[@]}")" || return 1

  jq -c --argjson states "$states" --argjson installed "$installed_json" '
    [ .harnesses
        | to_entries[]
        | .key as $order
        | .value
        | select(.name as $n | $installed | index($n))
        | . as $h
        | [ .sensors | to_entries[] | { label: .key, value: ($states[.value] | tonumber?) } ] as $quotas
        | [ $quotas[].value | numbers ] as $values
        | if (.sensors | length) == 0 then
            { score: $h.fixedScore, source: "fixed" }
          elif ($values | length) == 0 then
            { score: null, source: "unknown" }
          else
            { score: ($values | max), source: "ha" }
          end
        | . + { name: $h.name, command: $h.command, order: $order, quotas: $quotas }
      ]
    # Unknown usage ranks behind everything with a score.
    | sort_by([(.score == null), (.score // 0), .order])
  ' "$AI_LAUNCHER_CONFIG"
}

# Set the color variables when FD $1 is a terminal and NO_COLOR is unset.
setup_colors() {
  local fd="$1"
  if [[ -t "$fd" && -z "${NO_COLOR:-}" ]]
  then
    C_RESET=$'\e[0m'
    C_BOLD=$'\e[1m'
    C_DIM=$'\e[2m'
    C_GREEN=$'\e[32m'
    C_YELLOW=$'\e[33m'
    C_RED=$'\e[31m'
  fi
}

# A 10-cell bar for a usage percentage, green/yellow/red; "?" when unknown.
render_bar() {
  local value="$1"
  local width=10
  local pct filled color bar=""

  if [[ -z "$value" || "$value" == null ]]
  then
    printf '%s%s    ?%s' "${C_DIM:-}" "$(printf '%*s' "$width" '' | tr ' ' '-')" "${C_RESET:-}"
    return 0
  fi

  pct="$(printf '%.0f' "$value")"
  filled=$(( (pct * width + 50) / 100 ))
  if (( filled > width ))
  then
    filled=$width
  fi

  if (( pct >= 80 ))
  then
    color="${C_RED:-}"
  elif (( pct >= 50 ))
  then
    color="${C_YELLOW:-}"
  else
    color="${C_GREEN:-}"
  fi

  local i
  for (( i = 0; i < width; i++ ))
  do
    if (( i < filled ))
    then
      bar+="█"
    else
      bar+="░"
    fi
  done
  printf '%s%s%s %3d%%' "$color" "$bar" "${C_RESET:-}" "$pct"
}

# Usage details of one ranking row: a bar per quota, or why there is none.
render_usage() {
  local row="$1"
  local source label value
  source="$(jq -r '.source' <<< "$row")"
  case "$source" in
    fixed)
      printf '%sfallback%s' "${C_DIM:-}" "${C_RESET:-}"
      return 0
      ;;
    unknown)
      printf '%susage unknown%s' "${C_DIM:-}" "${C_RESET:-}"
      return 0
      ;;
  esac

  local sep=""
  while IFS=$'\t' read -r label value
  do
    printf '%s%s %s' "$sep" "$label" "$(render_bar "$value")"
    sep="   "
  done < <(jq -r '.quotas[] | [.label, (.value // "null" | tostring)] | @tsv' <<< "$row")
}

print_status() {
  local rows="$1"
  local row name

  setup_colors 1
  while IFS= read -r row
  do
    name="$(jq -r '.name' <<< "$row")"
    printf '%s%-12s%s %s%-32s%s %s\n' \
      "${C_BOLD:-}" "$name" "${C_RESET:-}" \
      "${C_DIM:-}" "$(jq -r '.command | join(" ")' <<< "$row")" "${C_RESET:-}" \
      "$(render_usage "$row")"
  done < <(jq -c '.[]' <<< "$rows")
}

main() {
  local status dry_run use

  while [[ -n "${1:-}" ]]
  do
    case "$1" in
      -h|--help)
        usage
        return 0
        ;;
      -s|--status)
        status=1
        shift
        ;;
      -n|--dry-run)
        dry_run=1
        shift
        ;;
      -u|--use)
        if [[ -z "${2:-}" ]]
        then
          usage >&2
          return 2
        fi
        use="$2"
        shift 2
        ;;
      --)
        shift
        break
        ;;
      *)
        break
        ;;
    esac
  done

  local states rows
  if [[ -n "${use:-}" ]]
  then
    states='{}'
  else
    states="$(ha_states)" || return 1
    # Without usage data the ranking means nothing: take the default harness.
    if [[ "$states" == "{}" && -z "${status:-}" ]]
    then
      use="$(jq -r '.default // empty' "$AI_LAUNCHER_CONFIG")"
    fi
  fi
  rows="$(ranking "$states")" || return 1

  if [[ -n "${status:-}" ]]
  then
    print_status "$rows"
    return 0
  fi

  local pick
  if [[ -n "${use:-}" ]]
  then
    pick="$(jq -c --arg n "$use" 'map(select(.name == $n)) | first // empty' <<< "$rows")"
  else
    pick="$(jq -c 'first // empty' <<< "$rows")"
  fi

  if [[ -z "$pick" ]]
  then
    printf 'ai: no usable harness%s\n' "${use:+ named $use}" >&2
    return 1
  fi

  local -a cmd
  mapfile -t cmd < <(jq -r '.command[]' <<< "$pick")
  setup_colors 2
  printf 'ai: %s%s%s  %s\n' \
    "${C_BOLD:-}" "$(jq -r '.name' <<< "$pick")" "${C_RESET:-}" \
    "$(render_usage "$pick")" >&2

  if [[ -n "${dry_run:-}" ]]
  then
    printf '%q ' "${cmd[@]}" "$@"
    printf '\n'
    return 0
  fi

  exec "${cmd[@]}" "$@"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
