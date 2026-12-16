#!/usr/bin/env bash
# Probe every ha-ingress hostname at one address: the load balancer or this
# host's own backend. Any HTTP answer below 500 counts as healthy, since most
# sites redirect to a sign-in or ask for credentials.
#
# Usage: ha-ingress-check NAME:PORT HOSTNAME...
#   NAME:PORT  where to connect (NAME is resolved, SNI stays HOSTNAME).
#              With port 443, plain HTTP on port 80 is checked too.

probe() {
  # probe HOSTNAME SCHEME ADDRESS PORT
  local host="$1" scheme="$2" address="$3" port="$4" code

  if ! code="$(curl --silent --output /dev/null --max-time 8 --retry 1 \
    --write-out '%{http_code}' --connect-to "::${address}:${port}" \
    "${scheme}://${host}/")" || (( 10#$code >= 500 ))
  then
    echo "${scheme}://${host} via ${address}:${port} failed (HTTP ${code})"
    return 1
  fi
}

main() {
  local address="${1%:*}" port="${1##*:}" host pid rc=0
  local -a pids=()
  shift

  for host in "$@"
  do
    probe "$host" https "$address" "$port" &
    pids+=("$!")
  done

  if [[ "$port" == 443 ]]
  then
    probe "$1" http "$address" 80 &
    pids+=("$!")
  fi

  for pid in "${pids[@]}"
  do
    wait "$pid" || rc=1
  done

  return "$rc"
}

main "$@"
