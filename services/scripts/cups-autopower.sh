# CUPS backend "autopower": switch the printer's power socket on through Home
# Assistant, wait for the printer to answer, then hand the job to the ipp
# backend. Device URI: autopower:/ipp://HOST[:PORT]/PATH
#
# Home Assistant gets a cups_printer_job event when a job starts and ends; an
# automation there switches the socket off an hour after the last one.
#
# Set by the wrapper: AUTOPOWER_HA_URL, AUTOPOWER_TOKEN_FILE, AUTOPOWER_SWITCH,
# AUTOPOWER_IPP_BACKEND, AUTOPOWER_WAIT (seconds for the printer to come up).

# Exit codes of a CUPS backend (cups/backend.h).
CUPS_BACKEND_OK=0
CUPS_BACKEND_FAILED=1
CUPS_BACKEND_RETRY=6

# Without arguments, CUPS asks which devices this backend offers.
if [[ $# -eq 0 ]]
then
  echo 'network autopower "Unknown" "Power on through Home Assistant, then IPP"'
  exit "$CUPS_BACKEND_OK"
fi

uri="${DEVICE_URI:-}"
target="${uri#autopower:/}"
if [[ "$target" == "$uri" || "$target" != *://* ]]
then
  echo "ERROR: device URI ${uri} is not autopower:/ipp://host/path" >&2
  exit "$CUPS_BACKEND_FAILED"
fi

# host[:port] of the printer, to see whether it is up.
hostport="${target#*://}"
hostport="${hostport%%/*}"
host="${hostport%:*}"
port="${hostport##*:}"
if [[ "$port" == "$hostport" ]]
then
  port=631
fi

printer_up() {
  curl --silent --output /dev/null --max-time 3 "http://${host}:${port}/"
}

# ha PATH JSON: POST to the Home Assistant API. The token goes in through
# curl's config on stdin, not on the command line (the process list).
ha() {
  local token
  token="$(< "$AUTOPOWER_TOKEN_FILE")" || return 1
  printf 'header = "Authorization: Bearer %s"\n' "$token" |
    curl --silent --show-error --fail --max-time 10 --config - \
      --header 'Content-Type: application/json' --data "$2" \
      --output /dev/null "${AUTOPOWER_HA_URL}/api/$1"
}

job_event() {
  ha events/cups_printer_job "{\"state\":\"$1\",\"printer\":\"${PRINTER:-}\"}" ||
    echo "WARNING: could not tell Home Assistant that the job ${1}ed" >&2
}

if ! printer_up
then
  echo "STATE: +connecting-to-device" >&2
  echo "INFO: Switching the printer on" >&2
  if ! ha services/switch/turn_on "{\"entity_id\":\"${AUTOPOWER_SWITCH}\"}"
  then
    echo "WARNING: Home Assistant did not switch ${AUTOPOWER_SWITCH} on" >&2
  fi

  deadline=$((SECONDS + AUTOPOWER_WAIT))
  until printer_up
  do
    if [[ "$SECONDS" -ge "$deadline" ]]
    then
      echo "ERROR: the printer at ${hostport} did not come up" >&2
      # The job stays queued and is tried again later.
      exit "$CUPS_BACKEND_RETRY"
    fi
    sleep 3
  done
  echo "STATE: -connecting-to-device" >&2
fi

job_event start
status=0
DEVICE_URI="$target" "$AUTOPOWER_IPP_BACKEND" "$@" || status=$?
job_event end
exit "$status"
