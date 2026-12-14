#!/usr/bin/env bash
# Start the agent harness with the most quota left. Usage comes from Home
# Assistant sensors; the config file (AI_LAUNCHER_CONFIG) lists the harnesses,
# see home-manager/devel/ai-launcher.nix.
#
# This runs every time "ai" is typed, so it stays at one curl and two jq
# processes: every fork costs noticeable time on a busy host.

usage() {
  cat <<EOF
Usage: $(basename "$0") [--status] [--dry-run] [--use NAME] [--] [ARGS...]

Start the agent harness with the lowest current usage (from Home Assistant)
and pass ARGS to it. Without usage data it starts the default harness.

Options:
  -s, --status    show every harness's usage and exit
  -n, --dry-run   print the command that would run and exit
  -u, --use NAME  start NAME regardless of usage
  -h, --help      show this help (use "-- --help" for the harness's help)
  --              stop option parsing, pass the rest to the harness
EOF
}

# Read everything static from the config in one jq call: the HA credential
# files, the template request, and the harnesses installed on this host.
load_config() {
  local name cmd
  INSTALLED=""

  {
    IFS= read -r HA_SERVER_FILE
    IFS= read -r HA_TOKEN_FILE
    IFS= read -r HA_PAYLOAD
    while IFS=$'\t' read -r name cmd
    do
      if command -v "$cmd" >/dev/null 2>&1
      then
        INSTALLED+="$name"$'\n'
      fi
    done
  } < <(
    jq -r '
      .homeAssistant.serverFile,
      .homeAssistant.tokenFile,
      ({
        template: "{%- set ns = namespace(d={}) -%}{%- for e in ids -%}{%- set ns.d = dict(ns.d, **{e: states(e)}) -%}{%- endfor -%}{{ ns.d | to_json }}",
        variables: { ids: [.harnesses[].sensors[]] | unique }
      } | tojson),
      (.harnesses[] | [.name, .command[0]] | @tsv)
    ' "$AI_LAUNCHER_CONFIG"
  )
}

# Print the raw sensor states as JSON, or nothing when HA cannot be asked.
fetch_states() {
  if [[ ! -r "$HA_SERVER_FILE" || ! -r "$HA_TOKEN_FILE" ]]
  then
    return 0
  fi

  local server
  server="$(< "$HA_SERVER_FILE")"

  # The token goes in through a header file, never the command line.
  curl --silent --fail --max-time "${AI_LAUNCHER_TIMEOUT:-3}" \
    --header @<(printf 'Authorization: Bearer %s\n' "$(< "$HA_TOKEN_FILE")") \
    --header 'Content-Type: application/json' \
    --data "$HA_PAYLOAD" \
    "${server%/}/api/template" || true
}

# Rank the installed harnesses and render the result, all in one jq call.
# mode=status prints a table. mode=pick prints a warning line (may be
# empty), the message line (empty: nothing usable), then the command, one
# argument per line.
decide() {
  local mode="$1"
  local states_raw="$2"
  local use="$3"
  local colors='{}'
  local fd=2

  if [[ "$mode" == status ]]
  then
    fd=1
  fi

  if [[ -t "$fd" && -z "${NO_COLOR:-}" ]]
  then
    colors='{"reset":"\u001b[0m","bold":"\u001b[1m","dim":"\u001b[2m","green":"\u001b[32m","yellow":"\u001b[33m","red":"\u001b[31m"}'
  fi

  jq -r \
    --arg mode "$mode" \
    --arg raw "$states_raw" \
    --arg use "$use" \
    --arg installed "$INSTALLED" \
    --argjson colors "$colors" '
    def c($k): $colors[$k] // "";
    def rep($n; $s): [range([$n, 0] | max)] | map($s) | join("");
    def rpad($n): . + rep($n - length; " ");
    # Cells 1-5 green, 6-8 yellow, 9-10 red, so a fuller bar shifts color.
    def level($p): if $p >= 80 then "red" elif $p >= 50 then "yellow" else "green" end;
    def bar($v):
      if $v == null then
        c("dim") + rep(10; "─") + "    ?" + c("reset")
      else
        ($v | round) as $p
        | ([(($p * 10 + 50) / 100 | floor), 10] | min) as $f
        # Line glyphs, not blocks: full-height blocks merge across rows.
        | ([range($f) | c(level(. * 10 + 5)) + "━"] | join(""))
          + c("reset") + c("dim") + rep(10 - $f; "─") + c("reset")
          + " " + c(level($p)) + ("   " + ($p | tostring))[-3:] + "%" + c("reset")
      end;
    def usage:
      if .source == "fixed" then c("dim") + "fallback" + c("reset")
      elif .source == "unknown" then c("dim") + "usage unknown" + c("reset")
      else [.quotas[] | "\(.label) \(bar(.value))"] | join("   ")
      end;

    (try ($raw | fromjson) catch null) as $parsed
    | (if ($parsed | type) == "object" then $parsed else null end) as $states
    | ($installed | split("\n") | map(select(. != ""))) as $inst
    | .default as $default
    | [ .harnesses
        | to_entries[]
        | .key as $order
        | .value
        | select(.name as $n | $inst | index($n))
        | . as $h
        | [ .sensors | to_entries[] | { label: .key, value: (($states // {})[.value] | tonumber?) } ] as $quotas
        | [ $quotas[].value | numbers ] as $values
        | if (.sensors | length) == 0 then { score: $h.fixedScore, source: "fixed" }
          elif ($values | length) == 0 then { score: null, source: "unknown" }
          else { score: ($values | max), source: "ha" }
          end
        | . + { name: $h.name, command: $h.command, order: $order, quotas: $quotas }
      ]
    # Unknown usage ranks behind everything with a score.
    | sort_by([(.score == null), (.score // 0), .order]) as $rows
    | if $mode == "status" then
        $rows[]
        | c("bold") + (.name | rpad(12)) + c("reset") + " " + usage
      else
        # Without usage data the ranking means nothing: take the default.
        (if $use != "" then $use elif $states == null then $default else null end) as $want
        | (if $want != null then ($rows | map(select(.name == $want)) | first)
           else ($rows | first) end) as $pick
        | (if $states == null and $use == "" then "ai: Home Assistant unreachable, usage unknown" else "" end),
          (if $pick == null then ""
           else "ai: " + c("bold") + $pick.name + c("reset") + "  " + ($pick | usage)
           end),
          ($pick.command // [] | .[])
      end
  ' "$AI_LAUNCHER_CONFIG"
}

main() {
  local status dry_run use=""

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

  load_config || return 1

  local states_raw=""
  if [[ -z "$use" ]]
  then
    states_raw="$(fetch_states)"
  fi

  if [[ -n "${status:-}" ]]
  then
    decide status "$states_raw" "" || return 1
    return 0
  fi

  local warning message
  local -a cmd=()
  {
    IFS= read -r warning
    IFS= read -r message
    mapfile -t cmd
  } < <(decide pick "$states_raw" "$use")

  if [[ -n "$warning" ]]
  then
    printf '%s\n' "$warning" >&2
  fi

  if [[ -z "$message" || "${#cmd[@]}" -eq 0 ]]
  then
    printf 'ai: no usable harness%s\n' "${use:+ named $use}" >&2
    return 1
  fi

  printf '%s\n' "$message" >&2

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
