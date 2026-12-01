# Usage: cli-proxy-api-paid-check POOL...
#
# Exit 1 while the latest request of any POOL went to a paid API key instead of
# a subscription, so Monit reports when paid usage starts and when it ends.
# Reads CLIProxyAPI's credential selection log lines. A pool without a request
# in the last 7 days counts as not paying.
(($#)) || {
  echo "usage: cli-proxy-api-paid-check POOL..." >&2
  exit 2
}

if ! log=$(journalctl --unit cli-proxy-api.service --since '-7 days' --output cat --quiet)
then
  echo "🚨 Unable to read the CLIProxyAPI journal"
  exit 1
fi

paid=()
for pool in "$@"
do
  last=$(grep -E "session-affinity: .* auth=.* model=${pool}\$" <<<"$log" | tail -n 1 || true)
  if [[ $last == *auth=*:apikey:* ]]
  then
    paid+=("$pool")
  fi
done

if ((${#paid[@]}))
then
  echo "💸 Paid API in use for: ${paid[*]}"
  exit 1
fi

echo "No pool is currently on a paid API key"
