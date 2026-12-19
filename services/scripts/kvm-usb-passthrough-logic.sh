#!/usr/bin/env bash
# shellcheck shell=bash
# USB_DEVICES, MANUFACTURERS, CALLBACKS, VIRSH_DOMAIN and SLEEP_INTERVAL are
# injected by the Nix wrapper, the helpers come from kvm-usb-lib.sh — do not
# define them here.
#
# Loop mode (--loop) is event driven:
#   - `udevadm monitor` (USB devices) and `virsh event` (domain lifecycle) run
#     in the background and write into one FIFO; the main loop sleeps in
#     `read -t` on it.
#   - A burst of events is debounced (DEBOUNCE, 1 s of quiet) into one wakeup,
#     so a replug is handled right after the burst; the Coral, which the guest
#     makes re-enumerate (1a6e:089a -> 18d1:9302), needs its new device fast.
#     Checks never overlap (one loop); events that arrive during a check are
#     queued and give exactly one follow-up check.
#   - After a check that a USB change triggered, one more check runs
#     SETTLE_INTERVAL seconds later, for a second re-enumeration.
#   - On a wakeup a fingerprint of the relevant host USB state (sysfs) plus
#     the qemu pid of the domain is compared with the one of the last fully
#     settled check. Equal: nothing to do, and no process is spawned (builtins
#     only). Different: full check.
#   - Every SLEEP_INTERVAL seconds, and on libvirt lifecycle events, a full
#     check runs regardless, for whatever events could miss.
#   - While a check acted or failed (or a device is ambiguous), nothing is
#     cached and the check is retried after SETTLE_INTERVAL / RETRY_INTERVAL.
# The full check reads the domain XML once and the host USB state once.

RETRY_INTERVAL="${RETRY_INTERVAL:-30}"
SETTLE_INTERVAL="${SETTLE_INTERVAL:-5}"
DEBOUNCE="${DEBOUNCE:-1}"
MAX_DEBOUNCE="${MAX_DEBOUNCE:-30}"
QEMU_RUN_DIR="${KVM_USB_QEMU_RUN:-/run/libvirt/qemu}"
VERBOSE="${VERBOSE:-}"

CACHED_FP=""
LAST_CHECK_FP=""
FP=""
LAST_SUMMARY=""
LAST_FAILURES=""
ACT_STREAK=0
CHECK_ACTED=0
CHECK_FAILED=0
CHECK_ABSENT=0
WAKE_REASON=""
EVENT_COUNT=0
EVENT_FD=""
WATCHER_PIDS=()

log() {
  printf '%s\n' "$*" >&2
}

init_configured_ids() {
  local device

  for device in "${!USB_DEVICES[@]}"
  do
    # CONFIGURED_IDS is read by scan_host in kvm-usb-lib.sh, which the Nix
    # wrapper concatenates in front of this file
    # shellcheck disable=SC2034
    CONFIGURED_IDS["${USB_DEVICES[$device]}"]=1
  done
}

# Logs the failures of a pass, but only when they differ from the last pass.
report_failures() {
  local sig

  sig="$(printf '%s\n' "$@")"
  if [[ "$#" -gt 0 && "$sig" != "$LAST_FAILURES" ]]
  then
    printf '%s\n' "$@" >&2
  fi
  LAST_FAILURES="$sig"
  if [[ "$#" -gt 0 ]]
  then
    LAST_SUMMARY="failed"
  fi
}

check_devices() {
  local device vendor model manufacturer host attached stale state table cb summary
  local -a matches attached_names=() absent_names=() failures=()

  CHECK_ACTED=0
  CHECK_FAILED=0
  CHECK_ABSENT=0

  # Without the domain XML nothing can be told: leave every device alone.
  if ! table="$(attached_table "$VIRSH_DOMAIN")"
  then
    CHECK_FAILED=1
    report_failures "❌ cannot read the XML of $VIRSH_DOMAIN, leaving all devices alone"
    return 1
  fi
  scan_host

  for device in "${!USB_DEVICES[@]}"
  do
    vendor="${USB_DEVICES[$device]%%:*}"
    model="${USB_DEVICES[$device]#*:}"
    manufacturer="${MANUFACTURERS[$device]:-}"

    host="$(host_addresses_cached "$vendor" "$model" "$manufacturer")"
    attached="$(table_addresses "$table" "$vendor" "$model")"

    if [[ -z "$host" ]]
    then
      CHECK_ABSENT=$((CHECK_ABSENT + 1))
      absent_names+=("$device")
      # Unplugged, or re-enumerated under its other ID (the Coral
      # switches from 1a6e:089a to 18d1:9302 once initialised): the
      # guest keeps a dead device until its hostdev entry is removed.
      stale="$(stale_addresses "$attached" "")"
      if [[ -n "$stale" ]]
      then
        log "⚠️  $device ($vendor:$model) left the host but is still attached — detaching"
        CHECK_ACTED=1
        detach_addresses "$vendor" "$model" "$stale"
      fi
      continue
    fi

    state=0
    attachment_state "$attached" "$host" || state=$?

    case "$state" in
      0)
        attached_names+=("$device")
        # Drop leftover entries from earlier addresses
        stale="$(stale_addresses "$attached" "$host")"
        if [[ -n "$stale" ]]
        then
          log "⚠️  $device has leftover entries at old addresses — detaching"
          CHECK_ACTED=1
          detach_addresses "$vendor" "$model" "$stale"
        fi
        continue
        ;;
      2)
        log "⚠️  $device is attached with a stale USB address (replugged?) — reattaching now..."
        ;;
      *)
        log "⚠️  $device is NOT attached — attaching now..."
        ;;
    esac

    mapfile -t matches <<<"$host"
    if [[ ${#matches[@]} -gt 1 ]]
    then
      CHECK_FAILED=1
      failures+=("❌ $device: ${#matches[@]} host devices match $vendor:$model (${matches[*]}); set services.kvm-usb-passthrough.manufacturers.$device")
      continue
    fi

    CHECK_ACTED=1
    if reattach_device "$vendor" "$model" "$attached" "${matches[0]}"
    then
      log "✅ $device is now attached to $VIRSH_DOMAIN"

      cb="${CALLBACKS[$device]:-}"
      if [[ -n "$cb" ]]
      then
        log "⚙️  Running callback for $device: $cb"
        eval "$cb" || true
      fi
    else
      CHECK_FAILED=1
      failures+=("❌ Failed to attach $device to $VIRSH_DOMAIN")
    fi
  done

  report_failures "${failures[@]}"

  if [[ "$CHECK_FAILED" -eq 0 && "$CHECK_ACTED" -eq 0 ]]
  then
    summary="✅ $VIRSH_DOMAIN in sync: attached [${attached_names[*]}], not on host [${absent_names[*]}]"
    if [[ -n "$VERBOSE" || "$summary" != "$LAST_SUMMARY" ]]
    then
      log "$summary"
    fi
    LAST_SUMMARY="$summary"
  fi

  [[ "$CHECK_FAILED" -eq 0 && "$CHECK_ABSENT" -eq 0 ]]
}

# Fingerprint of everything a check depends on that sysfs and the run
# directory can tell: the configured host devices (ID, manufacturer, bus and
# device number) and the qemu pid of the domain. Builtins only, no process
# is spawned.
compute_fingerprint() {
  local i qpid=none pidfile="$QEMU_RUN_DIR/$VIRSH_DOMAIN.pid"

  scan_host
  FP=""
  for i in "${!HOST_VID[@]}"
  do
    FP+="${HOST_VID[i]}:${HOST_PID[i]}:${HOST_MAN[i]}@${HOST_ADDR[i]};"
  done
  if [[ -r "$pidfile" ]]
  then
    IFS= read -r qpid <"$pidfile" || true
  fi
  FP+="qemu=$qpid"
}

# Runs a long-lived watcher; announces its end on stdout (the event FIFO).
run_watcher() {
  local name="$1" child

  shift
  "$@" &
  child=$!
  trap 'kill "$child" 2>/dev/null' TERM
  wait "$child" || true
  echo "@dead $name"
}

stop_watchers() {
  local pid

  for pid in "${WATCHER_PIDS[@]}"
  do
    kill "$pid" 2>/dev/null || true
  done
}

start_watchers() {
  local fifo_dir

  fifo_dir="$(mktemp -d)"
  mkfifo "$fifo_dir/events"
  # Read-write, so opening never blocks and the FIFO never reports EOF.
  exec {EVENT_FD}<>"$fifo_dir/events"
  rm -rf "$fifo_dir"

  trap stop_watchers EXIT

  run_watcher udev udevadm monitor --udev --subsystem-match=usb/usb_device >&"$EVENT_FD" &
  WATCHER_PIDS+=("$!")
  run_watcher libvirt virsh event --domain "$VIRSH_DOMAIN" --event lifecycle --loop >&"$EVENT_FD" &
  WATCHER_PIDS+=("$!")
}

# Sets WAKE_REASON to the most important of dead > lifecycle > udev.
set_wake_reason() {
  case "$1" in
    dead)
      WAKE_REASON=dead
      ;;
    lifecycle)
      if [[ "$WAKE_REASON" != "dead" ]]
      then
        WAKE_REASON=lifecycle
      fi
      ;;
    *)
      if [[ "$WAKE_REASON" != "dead" && "$WAKE_REASON" != "lifecycle" ]]
      then
        WAKE_REASON=udev
      fi
      ;;
  esac
}

# Classifies one line of the event FIFO. Fails for lines that are no event
# (the headers udevadm prints).
classify_event() {
  case "$1" in
    "@dead "*)
      log "❌ watcher ${1#@dead } exited"
      set_wake_reason dead
      ;;
    *lifecycle*)
      log "ℹ️  libvirt: $1"
      set_wake_reason lifecycle
      ;;
    *)
      if [[ "$1" =~ ^(UDEV|KERNEL)[[:space:]]+\[ ]]
      then
        EVENT_COUNT=$((EVENT_COUNT + 1))
        set_wake_reason udev
      else
        return 1
      fi
      ;;
  esac
}

# Sleeps up to $1 seconds on the event FIFO. On an event, waits until the
# stream has been quiet for DEBOUNCE seconds (at most MAX_DEBOUNCE) so that a
# burst is one wakeup. Sets WAKE_REASON: timeout, udev, lifecycle or dead.
wait_for_wake() {
  local timeout="$1" deadline remain line rc debounce_start

  WAKE_REASON=timeout
  EVENT_COUNT=0
  deadline=$((SECONDS + timeout))

  while true
  do
    remain=$((deadline - SECONDS))
    if [[ "$remain" -lt 1 ]]
    then
      return 0
    fi

    rc=0
    read -r -t "$remain" -u "$EVENT_FD" line || rc=$?
    if [[ "$rc" -gt 128 ]]
    then
      return 0
    elif [[ "$rc" -ne 0 ]]
    then
      log "❌ event stream closed"
      WAKE_REASON=dead
      return 0
    fi

    if classify_event "$line"
    then
      break
    fi
  done

  debounce_start=$SECONDS
  while [[ $((SECONDS - debounce_start)) -lt "$MAX_DEBOUNCE" ]] &&
    read -r -t "$DEBOUNCE" -u "$EVENT_FD" line
  do
    classify_event "$line" || true
  done
  return 0
}

watch_loop() {
  local force=1 next_full=0 fp_before interval=0 followup=""

  init_configured_ids
  start_watchers

  log "kvm-usb-passthrough: watching ${#USB_DEVICES[@]} devices for $VIRSH_DOMAIN" \
    "(udev + libvirt events, safety check every ${SLEEP_INTERVAL}s," \
    "retry every ${RETRY_INTERVAL}s while out of sync)"

  while true
  do
    compute_fingerprint
    if [[ "$SECONDS" -ge "$next_full" ]]
    then
      force=1
    fi

    if [[ -n "$force" || -z "$CACHED_FP" || "$FP" != "$CACHED_FP" ]]
    then
      if [[ -n "$CACHED_FP" && "$FP" != "$CACHED_FP" ]]
      then
        log "ℹ️  USB or domain state changed — checking"
      fi
      fp_before="$FP"
      if [[ "$FP" != "$LAST_CHECK_FP" ]]
      then
        followup=1
      fi
      LAST_CHECK_FP="$FP"
      CACHED_FP=""

      check_devices || true

      if [[ "$CHECK_FAILED" -eq 0 && "$CHECK_ACTED" -eq 0 ]]
      then
        ACT_STREAK=0
        interval="$SLEEP_INTERVAL"
        if [[ -n "$followup" ]]
        then
          # A USB change triggered this check: look again soon.
          interval="$SETTLE_INTERVAL"
          followup=""
        fi
        # Cache only if nothing moved while checking.
        compute_fingerprint
        if [[ "$FP" == "$fp_before" ]]
        then
          CACHED_FP="$FP"
        fi
      elif [[ "$CHECK_FAILED" -eq 0 && "$ACT_STREAK" -lt 3 ]]
      then
        # We changed something: verify soon.
        ACT_STREAK=$((ACT_STREAK + 1))
        interval="$SETTLE_INTERVAL"
      else
        interval="$RETRY_INTERVAL"
      fi
      next_full=$((SECONDS + interval))
      force=""
    fi

    interval=$((next_full - SECONDS))
    if [[ "$interval" -lt 1 ]]
    then
      interval=1
    fi
    wait_for_wake "$interval"
    case "$WAKE_REASON" in
      dead)
        return 1
        ;;
      lifecycle)
        force=1
        ;;
    esac
  done
}

main() {
  case "${1:-}" in
    loop | --loop | -l)
      watch_loop
      ;;
    *)
      VERBOSE=1
      init_configured_ids
      check_devices
      ;;
  esac
}

main "$@"
