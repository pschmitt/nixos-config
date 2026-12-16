#!/usr/bin/env bash
# Point the load-balanced hostnames at this host while the load balancer is down,
# and back at the load balancer once it has recovered.
#
# Runs once per timer tick. Normal operation makes no Cloudflare calls: the
# records belong to tofu, and this only touches them on a state change.
#
# Environment (set by the NixOS module):
#   HOSTNAMES            space-separated A records to move
#   LB_NAME              DNS name that always resolves to the load balancer
#   FALLBACK_NAME        DNS name that always resolves to this host
#   PROBE_HOST           SNI/Host used for the health checks
#   PROBE_PATH           path that answers 200 when healthy
#   SELF_ADDRESS         local address where this host serves PROBE_HOST
#   FAIL_THRESHOLD       consecutive failed LB probes before failing over
#   RECOVER_THRESHOLD    consecutive good LB probes before failing back
#   RESOLVER             DNS server for LB_NAME/FALLBACK_NAME
#   STATE_DIRECTORY      set by systemd
#   CREDENTIALS_DIRECTORY with cloudflare-email and cloudflare-api-key

log() {
  echo "$*" >&2
}

state_get() {
  local file="${STATE_DIRECTORY}/$1"
  if [[ -r "$file" ]]
  then
    cat "$file"
  else
    echo "$2"
  fi
}

state_set() {
  printf '%s\n' "$2" > "${STATE_DIRECTORY}/$1"
}

resolve() {
  dig +short +time=3 +tries=2 A "$1" "@${RESOLVER}" | \
    grep -E '^[0-9]+(\.[0-9]+){3}$' | head -1
}

probe() {
  # probe ADDRESS: is PROBE_HOST healthy when reached at ADDRESS:443?
  curl --silent --fail --output /dev/null --max-time 5 \
    --resolve "${PROBE_HOST}:443:$1" "https://${PROBE_HOST}${PROBE_PATH}"
}

cf() {
  # cf METHOD PATH [JSON]
  local method="$1" path="$2" data="${3:-}"
  local -a args=(
    --silent --show-error --fail-with-body --max-time 15
    --request "$method"
    --header "X-Auth-Email: $(< "${CREDENTIALS_DIRECTORY}/cloudflare-email")"
    --header "X-Auth-Key: $(< "${CREDENTIALS_DIRECTORY}/cloudflare-api-key")"
    --header "Content-Type: application/json"
  )
  if [[ -n "$data" ]]
  then
    args+=(--data "$data")
  fi
  curl "${args[@]}" "https://api.cloudflare.com/client/v4${path}"
}

point_records_at() {
  # point_records_at ADDRESS: set every hostname's A record to ADDRESS.
  local target="$1" zones name zone_id records record_id content rc=0

  if ! zones="$(cf GET '/zones?per_page=50' | jq -r '.result[] | "\(.name) \(.id)"')"
  then
    log "Cannot list Cloudflare zones"
    return 1
  fi

  for name in $HOSTNAMES
  do
    # The longest zone that is a suffix of the name owns it.
    zone_id="$(awk -v n="$name" '
      n == $1 || substr(n, length(n) - length($1)) == "." $1 {
        if (length($1) > best) { best = length($1); id = $2 }
      }
      END { print id }' <<< "$zones")"
    if [[ -z "$zone_id" ]]
    then
      log "$name: no Cloudflare zone"
      rc=1
      continue
    fi

    if ! records="$(cf GET "/zones/${zone_id}/dns_records?type=A&name.exact=${name}" | \
      jq -r '.result[] | "\(.id) \(.content)"')"
    then
      log "$name: cannot list records"
      rc=1
      continue
    fi
    if [[ "$(grep -c . <<< "$records")" -ne 1 ]]
    then
      log "$name: expected exactly one A record, leaving it alone"
      rc=1
      continue
    fi

    read -r record_id content <<< "$records"
    if [[ "$content" == "$target" ]]
    then
      continue
    fi
    if cf PATCH "/zones/${zone_id}/dns_records/${record_id}" \
      "$(jq -nc --arg c "$target" '{content: $c}')" > /dev/null
    then
      log "$name: $content -> $target"
    else
      log "$name: update failed"
      rc=1
    fi
  done

  return "$rc"
}

main() {
  local lb_address fallback_address mode fails oks target

  lb_address="$(resolve "$LB_NAME")"
  fallback_address="$(resolve "$FALLBACK_NAME")"
  if [[ -z "$lb_address" || -z "$fallback_address" ]]
  then
    log "Cannot resolve $LB_NAME or $FALLBACK_NAME, skipping this round"
    return 0
  fi

  mode="$(state_get mode lb)"
  fails="$(state_get fails 0)"
  oks="$(state_get oks 0)"

  if probe "$lb_address"
  then
    fails=0
    oks=$((oks + 1))
  else
    oks=0
    fails=$((fails + 1))
    log "Load balancer probe failed ($fails/$FAIL_THRESHOLD)"
  fi
  state_set fails "$fails"
  state_set oks "$oks"

  if [[ "$mode" == lb && "$fails" -ge "$FAIL_THRESHOLD" ]]
  then
    # Taking over only helps if this host can serve the traffic itself.
    if ! probe "$SELF_ADDRESS"
    then
      log "Load balancer down, but this host is not healthy either: staying put"
      return 0
    fi
    log "Load balancer down: failing over to $fallback_address"
    mode=fallback
  elif [[ "$mode" == fallback && "$oks" -ge "$RECOVER_THRESHOLD" ]]
  then
    log "Load balancer healthy again: failing back to $lb_address"
    mode=lb
  elif [[ "$(state_get dirty 0)" != 1 ]]
  then
    return 0
  fi

  if [[ "$mode" == fallback ]]
  then
    target="$fallback_address"
  else
    target="$lb_address"
  fi

  state_set mode "$mode"
  if point_records_at "$target"
  then
    state_set dirty 0
  else
    # Retry on the next tick.
    state_set dirty 1
    return 1
  fi
}

main "$@"
