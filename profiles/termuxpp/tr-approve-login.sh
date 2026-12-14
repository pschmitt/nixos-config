#!/usr/bin/env bash
# Approve a pending Trade Republic web login in the TR app on this device.
#
# Home Assistant's traderepublic integration runs this over SSH (a forced
# command) while a web login it started waits for approval. The PINs come on
# stdin, never as arguments: line 1 is the Trade Republic PIN, line 2 the
# optional device PIN for the lock screen. Nothing here stores or prints them.
#
# The UI is driven as root on the Android side (su) with input and
# uiautomator: it taps the login's push notification, or opens the app when
# none comes. Only the "New web login attempt" sheet is approved; anything
# else ends with an error.

TR_PACKAGE="de.traderepublic.app"
TIMEOUT="${TR_APPROVE_LOGIN_TIMEOUT:-100}"
NOTIFICATION_WAIT="${TR_APPROVE_LOGIN_NOTIFICATION_WAIT:-30}"
NOTIFICATION_TITLE="Approve web login"
DUMP=/data/local/tmp/tr-approve-login.xml

TR_PIN=""
DEVICE_PIN=""
XML=""
WAS_ASLEEP=""
UNLOCKED=""
APPROVED=""

# Each line carries the seconds since the start.
log() {
  printf 'tr-approve-login [%3ds]: %s\n' "$SECONDS" "$*" >&2
}

usage() {
  cat <<EOF
Usage: tr-approve-login [-h|--help]

Reads the Trade Republic PIN (line 1) and the device PIN (line 2, optional)
from stdin and approves the pending web login in the Trade Republic app.
EOF
}

# One root shell on the Android side for the whole run.
start_root() {
  coproc ROOT { su -c sh 2>&1; }
}

# Run a command in the root shell and print its output; returns its status.
root() {
  local marker="__tr_approve_${RANDOM}${RANDOM}__"
  local line rc
  # </dev/null: commands such as cmd read stdin, which is this shell's script.
  printf '{ %s\n} </dev/null\necho "%s $?"\n' "$1" "$marker" >&"${ROOT[1]}"
  while IFS= read -r -t 30 line <&"${ROOT[0]}"
  do
    if [[ $line == *"$marker "* ]]
    then
      [[ -n ${line%%"$marker "*} ]] && printf '%s\n' "${line%%"$marker "*}"
      rc="${line##*"$marker "}"
      return "$rc"
    fi
    printf '%s\n' "$line"
  done
  log "root shell did not answer"
  return 124
}

dump_ui() {
  XML="$(root "uiautomator dump $DUMP >/dev/null 2>&1; cat $DUMP; echo; rm -f $DUMP")"
}

has_text() {
  [[ $XML == *"text=\"$1\""* ]]
}

has_text_like() {
  grep -q -i -E "text=\"[^\"]*$1[^\"]*\"" <<< "$XML"
}

# Centre of the first node whose text matches the ERE, as "x y".
center_of() {
  local node
  node="$(grep -o -E '<node [^>]*>' <<< "$XML" |
    grep -E "text=\"$1\"" | head -n 1)" || return 1
  [[ $node =~ bounds=\"\[([0-9]+),([0-9]+)\]\[([0-9]+),([0-9]+)\]\" ]] || return 1
  echo "$(( (BASH_REMATCH[1] + BASH_REMATCH[3]) / 2 )) $(( (BASH_REMATCH[2] + BASH_REMATCH[4]) / 2 ))"
}

tap_text() {
  local xy
  xy="$(center_of "$1")" || return 1
  root "input tap $xy" >/dev/null
}

# The keypad's digits are separate nodes; tap each digit of the PIN.
enter_pin() {
  local pin="$1" digit i
  for (( i = 0; i < ${#pin}; i++ ))
  do
    digit="${pin:i:1}"
    tap_text "$digit" || {
      log "keypad digit not found"
      return 1
    }
    sleep 0.25
  done
}

# Capture first: grep -q closing the pipe early would fail root under pipefail.
is_locked() {
  local dump
  dump="$(root "dumpsys window")"
  [[ $dump == *mDreamingLockscreen=true* ]]
}

unlock_device() {
  local power deadline
  power="$(root "dumpsys power")"
  if [[ $power != *mWakefulness=Awake* ]]
  then
    WAS_ASLEEP=1
    log "screen is off, waking the device"
  fi
  root "input keyevent KEYCODE_WAKEUP" >/dev/null
  if ! is_locked
  then
    log "device is already unlocked"
    return 0
  fi
  log "device is locked, unlocking"
  if [[ -z $DEVICE_PIN ]]
  then
    log "device is locked and no device PIN was given"
    return 1
  fi
  root "wm dismiss-keyguard" >/dev/null || return 1
  deadline=$(( SECONDS + 10 ))
  while (( SECONDS < deadline ))
  do
    dump_ui
    if [[ $XML == *'resource-id="com.android.systemui:id/pinEntry"'* ]]
    then
      break
    fi
    sleep 0.5
  done
  if [[ $XML != *'resource-id="com.android.systemui:id/pinEntry"'* ]]
  then
    log "Android PIN screen did not appear"
    return 1
  fi

  # Submit once so a rejected PIN cannot trigger repeated lockout attempts.
  log "Android PIN screen ready, submitting device PIN"
  root "input -d 0 text $DEVICE_PIN && input -d 0 keyevent KEYCODE_ENTER" >/dev/null || return 1
  deadline=$(( SECONDS + 8 ))
  while (( SECONDS < deadline ))
  do
    if ! is_locked
    then
      UNLOCKED=1
      log "device unlocked"
      return 0
    fi
    sleep 0.5
  done
  log "device remained locked after PIN submission"
  return 1
}

# am start, not monkey: monkey gets killed when started from the guest's su.
open_app() {
  local activity
  # No pipeline here: bash closes the coprocess's descriptors in pipelines.
  activity="$(root "cmd package resolve-activity --brief -c android.intent.category.LAUNCHER $TR_PACKAGE")"
  activity="${activity##*$'\n'}"
  if [[ $activity != "$TR_PACKAGE"/* ]]
  then
    log "Trade Republic app not found"
    return 1
  fi
  log "opening the app ($activity)"
  root "am start -n $activity >/dev/null 2>&1" >/dev/null
}

has_login_notification() {
  local dump
  dump="$(root "dumpsys notification --noredact")"
  [[ $dump == *"android.title=String ($NOTIFICATION_TITLE)"* ]]
}

# Tap the newest (topmost) login notification in the shade: it opens the
# approval for this login. Tapping removes it, too.
tap_notification() {
  has_login_notification || return 1
  log "found a login notification, opening the shade"
  root "cmd statusbar expand-notifications" >/dev/null
  sleep 1
  dump_ui
  if tap_text "$NOTIFICATION_TITLE"
  then
    log "tapped the login notification"
    return 0
  fi
  log "the login notification is not visible in the shade"
  root "cmd statusbar collapse" >/dev/null
  return 1
}

# Prefer the push, which is TR's own way to the approval; without one within
# NOTIFICATION_WAIT seconds (no permission, Doze, a late push), open the app,
# which shows a pending login after its PIN as well.
open_login() {
  local deadline=$(( SECONDS + NOTIFICATION_WAIT ))
  log "waiting up to ${NOTIFICATION_WAIT}s for the login notification"
  while (( SECONDS < deadline ))
  do
    tap_notification && return 0
    sleep 2
  done
  log "no login notification, opening the app"
  open_app
}

# The "Approve web login" pushes stay in the shade after the approval: swipe
# them away. A swipe on one can take the whole Trade Republic group with it.
dismiss_notifications() {
  local i xy y
  has_login_notification || {
    log "no login notifications left"
    return 0
  }
  root "cmd statusbar expand-notifications" >/dev/null
  sleep 1
  for (( i = 0; i < 5; i++ ))
  do
    dump_ui
    xy="$(center_of "$NOTIFICATION_TITLE")" || break
    y="${xy#* }"
    log "swiping a login notification away"
    root "input swipe ${xy% *} $y 1150 $y 250" >/dev/null
    sleep 1
  done
  root "cmd statusbar collapse" >/dev/null
  has_login_notification && log "warning: a login notification is still there"
  return 0
}

# Leave the device as it was: no shade, no portfolio on screen, locked again
# if it was locked (the keyguard returns once the screen has been off for the
# lock-after delay, 5 s by default), screen off if it was off.
cleanup() {
  local rc=$?
  [[ -n ${ROOT_PID:-} ]] || return 0
  log "cleaning up: back to the home screen"
  root "cmd statusbar collapse; input keyevent KEYCODE_HOME" >/dev/null || true
  dismiss_notifications || true
  if [[ -n $WAS_ASLEEP || -n $UNLOCKED ]]
  then
    log "turning the screen off"
    root "input keyevent KEYCODE_SLEEP" >/dev/null || true
  fi
  if [[ -n $UNLOCKED && -z $WAS_ASLEEP ]]
  then
    sleep 6
    root "input keyevent KEYCODE_WAKEUP" >/dev/null || true
    if is_locked
    then
      log "device is locked again, screen on as before"
    else
      log "warning: the device did not lock again"
    fi
  fi
  { printf 'exit\n' >&"${ROOT[1]}"; } 2>/dev/null || true
  log "done (exit $rc)"
}

main() {
  # SSH Host (ssh_host) runs `true` to test the connection when it is set up
  # and as its health check: answer it, and `false`, without touching the
  # device.
  case "${SSH_ORIGINAL_COMMAND:-}" in
    true)
      return 0
      ;;
    false)
      return 1
      ;;
  esac

  case "${1:-}" in
    -h|--help)
      usage
      return 0
      ;;
    "")
      ;;
    *)
      usage >&2
      return 2
      ;;
  esac

  IFS= read -r TR_PIN || true
  IFS= read -r DEVICE_PIN || true
  if [[ ! $TR_PIN =~ ^[0-9]{4,8}$ ]] || [[ -n $DEVICE_PIN && ! $DEVICE_PIN =~ ^[0-9]{4,16}$ ]]
  then
    log "expected the TR PIN and an optional device PIN (digits) on stdin"
    return 2
  fi

  local device_pin_state="no device PIN"
  [[ -n $DEVICE_PIN ]] && device_pin_state="device PIN given"
  log "starting (timeout ${TIMEOUT}s, $device_pin_state)"
  start_root
  trap cleanup EXIT

  unlock_device || return 1
  open_login || return 1
  sleep 2

  local deadline=$(( SECONDS + TIMEOUT ))
  local tried_notification="" pin_after_approve="" last_state="" pin_entries=0
  while (( SECONDS < deadline ))
  do
    dump_ui
    if has_text "Enter your PIN"
    then
      # A PIN screen right after a PIN entry means it was rejected: stop
      # before repeated wrong PINs lock the account.
      if [[ $last_state == pin ]] || (( pin_entries >= 4 ))
      then
        log "the app did not accept the PIN, giving up"
        return 1
      fi
      last_state=pin
      pin_entries=$(( pin_entries + 1 ))
      log "PIN screen: entering the app PIN (entry $pin_entries${APPROVED:+, after approving})"
      enter_pin "$TR_PIN" || return 1
      [[ -n $APPROVED ]] && pin_after_approve=1
      sleep 3
      continue
    fi
    # Without notifications the app never hears of the login when closed.
    if has_text_like 'send you notifications' && has_text "Allow"
    then
      log "allowing the app's notifications"
      tap_text "Allow" || return 1
      sleep 1.5
      continue
    fi
    if has_text "New web login attempt" && has_text "Approve"
    then
      if ! has_text "Confirm within"
      then
        log "login sheet without a running countdown, not approving"
        return 1
      fi
      last_state=sheet
      log "login sheet with a running countdown: approving"
      tap_text "Approve" || return 1
      APPROVED=1
      sleep 2.5
      continue
    fi
    if [[ $last_state != other ]]
    then
      log "waiting: neither the PIN screen nor the login sheet is showing"
    fi
    last_state=other
    if [[ -n $pin_after_approve ]]
    then
      log "approval submitted"
      return 0
    fi
    # Neither PIN nor sheet: a push that came late may still lead there.
    if [[ -z $tried_notification ]] && (( SECONDS > deadline - TIMEOUT + 6 ))
    then
      tried_notification=1
      log "nothing after 6s, trying the login notification again"
      if tap_notification
      then
        sleep 3
        continue
      fi
      open_app || true
    fi
    sleep 2
  done
  log "timed out (approved: ${APPROVED:-no})"
  return 1
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
