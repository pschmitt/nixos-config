#!/usr/bin/env bash
# Probe every load-balanced hostname at one address: the load balancer or this
# host's own backend. Any HTTP answer below 500 counts as healthy, since most
# sites redirect to a sign-in or ask for credentials.
#
# Prints a summary line for Monit, followed by one line per failed probe.
#
# Usage: lb-check NAME:PORT HOSTNAME...
#   NAME:PORT  where to connect (NAME is resolved, SNI stays HOSTNAME).
#              With port 443, plain HTTP on port 80 is checked too.
#              Append +proxy to the port to send a PROXY protocol header.

probe() {
  # probe HOSTNAME SCHEME ADDRESS PORT: print "URL STATUS SECONDS CURL_EXIT"
  local host="$1" scheme="$2" address="$3" port="$4" out rc=0
  local -a args=()

  if [[ "$port" == *+proxy ]]
  then
    port="${port%+proxy}"
    args+=(--haproxy-protocol)
  fi

  out="$(curl --silent --output /dev/null --max-time 8 --retry 1 "${args[@]}" \
    --write-out '%{http_code} %{time_total}' \
    --connect-to "::${address}:${port}" "${scheme}://${host}/")" || rc=$?
  echo "${scheme}://${host} ${out} ${rc}"
}

summarize() {
  # summarize TARGET: read probe lines, exit 1 if any failed.
  awk -v target="$1" '
    {
      total++
      codes[$2]++
      sum += $3
      if ($3 >= max) { max = $3; slowest = $1; sub(/^[a-z]+:\/\//, "", slowest) }
      if ($4 != 0 || $2 >= 500) {
        failed = failed sprintf("\n%s: HTTP %s, curl exit %s, %.2fs", $1, $2, $4, $3)
        bad++
      }
    }
    END {
      printf "%s %d/%d via %s, avg %.2fs, max %.2fs (%s), status", \
        bad ? "FAIL" : "OK", total - bad, total, target, sum / total, max, slowest
      PROCINFO["sorted_in"] = "@ind_str_asc"
      for (code in codes) printf " %s:%d", code, codes[code]
      print failed
      exit bad ? 1 : 0
    }'
}

main() {
  local target="$1" address="${1%:*}" port="${1##*:}" host
  shift

  {
    for host in "$@"
    do
      probe "$host" https "$address" "$port" &
    done

    if [[ "$port" == 443 ]]
    then
      probe "$1" http "$address" 80 &
    fi

    wait
  } | summarize "$target"
}

main "$@"
