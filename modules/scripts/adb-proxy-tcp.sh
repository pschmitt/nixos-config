# Expose one ADB device on TCP ports of this host.
#
# A device's adbd also listens on TCP (DEVICE_PORT, 5555 by default). This
# script picks the device by MATCH, forwards LOCAL_PORT on loopback to that
# port through the device's best ADB transport (USB preferred), and runs a
# socat listener per LISTEN entry in front of it. Clients then run
# `adb connect HOST:PORT`; adbd still asks them to authorize their key.
#
# Matching mirrors the adb:: zsh helpers (`adb::shell -d MATCH`): a
# case-insensitive substring of the serial or of the model, product or device
# name that `adb devices -l` reports.
#
# Environment:
#   MATCH          device match string (required)
#   LOCAL_PORT     loopback port of the adb forward (required)
#   DEVICE_PORT    adbd TCP port on the device (default 5555)
#   LISTEN         space-separated listeners: ADDR:PORT or %IFACE:PORT
#   PREFER_USB     1 to prefer a USB transport (default 1)
#   ENSURE_TCPIP   1 to run `adb tcpip` when adbd does not listen on TCP
#   INTERVAL       seconds between checks (default 5)

MATCH="${MATCH:?MATCH is required}"
LOCAL_PORT="${LOCAL_PORT:?LOCAL_PORT is required}"
DEVICE_PORT="${DEVICE_PORT:-5555}"
LISTEN="${LISTEN:-}"
PREFER_USB="${PREFER_USB:-1}"
ENSURE_TCPIP="${ENSURE_TCPIP:-0}"
INTERVAL="${INTERVAL:-5}"

log() {
  echo "$*" >&2
}

# Serials identify a device; log only a short hash of them.
serial_id() {
  printf '%s' "$1" | sha256sum | cut -c1-8
}

# Ports this proxy serves: a transport through them would be the proxy itself.
own_ports() {
  local entry
  echo "$LOCAL_PORT"
  for entry in $LISTEN
  do
    echo "${entry##*:}"
  done
}

# Print the serial of the device to use, USB first when PREFER_USB=1.
resolve_device() {
  local match_lc="${MATCH,,}"
  local -a own
  mapfile -t own < <(own_ports)

  adb devices -l 2>/dev/null | awk \
    -v want="$match_lc" \
    -v prefer_usb="$PREFER_USB" \
    -v own="${own[*]}" '
    BEGIN {
      n = split(own, ports, " ")
      for (i = 1; i <= n; i++) own_port[ports[i]] = 1
    }
    NR == 1 || NF < 2 || $2 != "device" { next }
    {
      serial = $1
      # Skip connections through this proxy (adb connect to one of our
      # ports, over any address of this host)
      if (serial ~ /:[0-9]+$/) {
        port = serial
        sub(/.*:/, "", port)
        if (port in own_port) next
      }
      hit = index(tolower(serial), want) > 0
      usb = 0
      for (i = 3; i <= NF; i++) {
        if ($i ~ /^usb:/) usb = 1
        if ($i ~ /^(model|product|device):/) {
          value = $i
          sub(/^[^:]*:/, "", value)
          if (index(tolower(value), want) > 0) hit = 1
        }
      }
      if (!hit) next
      if (usb && prefer_usb == "1" && usb_pick == "") usb_pick = serial
      if (first == "") first = serial
    }
    END {
      if (usb_pick != "") print usb_pick
      else if (first != "") print first
      else exit 1
    }'
}

forward_active() {
  local serial="$1"
  adb forward --list 2>/dev/null |
    awk -v s="$serial" -v l="tcp:$LOCAL_PORT" -v r="tcp:$DEVICE_PORT" \
      '$1 == s && $2 == l && $3 == r { found = 1 } END { exit !found }'
}

# adbd only listens on TCP when service.adb.tcp.port is set (`adb tcpip`).
ensure_tcpip() {
  local serial="$1" port

  # A TCP transport on DEVICE_PORT already proves adbd listens there
  [[ "$serial" == *":$DEVICE_PORT" ]] && return 0

  port="$(adb -s "$serial" shell getprop service.adb.tcp.port 2>/dev/null | tr -d '\r')"
  [[ "$port" == "$DEVICE_PORT" ]] && return 0

  if [[ "$ENSURE_TCPIP" != 1 ]]
  then
    log "device $(serial_id "$serial"): adbd does not listen on tcp:$DEVICE_PORT (service.adb.tcp.port='${port}')"
    return 0
  fi

  log "device $(serial_id "$serial"): enabling adbd on tcp:$DEVICE_PORT (adbd restarts)"
  adb -s "$serial" tcpip "$DEVICE_PORT" >/dev/null 2>&1 || return 1
  sleep 2
  timeout 30 adb -s "$serial" wait-for-device >/dev/null 2>&1
}

start_listeners() {
  local entry iface port addr
  for entry in $LISTEN
  do
    port="${entry##*:}"
    if [[ "$entry" == %* ]]
    then
      iface="${entry%:*}"
      iface="${iface#%}"
      socat \
        "TCP6-LISTEN:${port},ipv6only=0,reuseaddr,fork,so-bindtodevice=${iface}" \
        "TCP4:127.0.0.1:${LOCAL_PORT}" &
    else
      addr="${entry%:*}"
      if [[ "$addr" == *:* ]]
      then
        socat \
          "TCP6-LISTEN:${port},bind=[${addr#[}],ipv6only=1,reuseaddr,fork" \
          "TCP4:127.0.0.1:${LOCAL_PORT}" &
      else
        socat \
          "TCP4-LISTEN:${port},bind=${addr},reuseaddr,fork" \
          "TCP4:127.0.0.1:${LOCAL_PORT}" &
      fi
    fi
    log "listening on ${entry}"
  done
}

maintain_forward() {
  local current="" serial
  while true
  do
    if serial="$(resolve_device)"
    then
      if [[ "$serial" != "$current" ]] || ! forward_active "$serial"
      then
        adb forward --remove "tcp:$LOCAL_PORT" >/dev/null 2>&1 || true
        if ensure_tcpip "$serial" &&
          adb -s "$serial" forward "tcp:$LOCAL_PORT" "tcp:$DEVICE_PORT" >/dev/null
        then
          log "forwarding tcp:$LOCAL_PORT to device $(serial_id "$serial") tcp:$DEVICE_PORT"
          current="$serial"
        else
          log "device $(serial_id "$serial"): forward failed, retrying"
          current=""
        fi
      fi
    elif [[ -n "$current" ]]
    then
      log "no device matches '$MATCH' anymore"
      adb forward --remove "tcp:$LOCAL_PORT" >/dev/null 2>&1 || true
      current=""
    fi
    sleep "$INTERVAL"
  done
}

main() {
  trap 'adb forward --remove "tcp:$LOCAL_PORT" >/dev/null 2>&1 || true; kill $(jobs -p) 2>/dev/null || true' EXIT

  start_listeners
  maintain_forward &

  # Any listener or the forward loop dying restarts the whole unit
  wait -n
  log "a child process exited, stopping"
  exit 1
}

main "$@"
