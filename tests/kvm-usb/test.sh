#!/usr/bin/env bash
# Tests for services/scripts/kvm-usb-*.sh with stub virsh/udevadm and a fake
# sysfs. Never touches libvirt. Needs real yq (yq-go) and jq on PATH.
#
#   tests/kvm-usb/test.sh [test_name...]

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LIB="$ROOT/services/scripts/kvm-usb-lib.sh"
LOGIC="$ROOT/services/scripts/kvm-usb-passthrough-logic.sh"
REAL_YQ="$(command -v yq)"
REAL_JQ="$(command -v jq)"

FAILS=0
T=""
SCRIPT_PID=""

pass() { printf '  ok   %s\n' "$*"; }
fail() {
  printf '  FAIL %s\n' "$*"
  FAILS=$((FAILS + 1))
}

check() {
  local msg="$1"
  shift
  if "$@"; then pass "$msg"; else fail "$msg"; fi
}

now() { echo "$EPOCHREALTIME"; }

setup() {
  T="$(mktemp -d)"
  mkdir -p "$T/bin" "$T/sys/bus/usb/devices" "$T/qemu"
  touch "$T/calls" "$T/attached" "$T/udev.events" "$T/virsh.events" "$T/callbacks"
  echo 4242 >"$T/qemu/ha.pid"
  export T REAL_YQ REAL_JQ

  cat >"$T/bin/virsh" <<'EOF'
#!/usr/bin/env bash
ts() { printf '%s' "$EPOCHREALTIME"; }
case "$1" in
  dumpxml)
    echo "$(ts) virsh dumpxml" >>"$T/calls"
    [[ -e "$T/fail-dumpxml" ]] && exit 1
    echo "<domain type='kvm'><name>ha</name><devices>"
    while read -r v p b d; do
      echo "<hostdev mode='subsystem' type='usb' managed='yes'><source><vendor id='$v'/><product id='$p'/><address bus='$b' device='$d'/></source><address type='usb' bus='0' port='1'/></hostdev>"
    done <"$T/attached"
    echo "</devices></domain>"
    ;;
  attach-device | detach-device)
    xml="$(cat)"
    v="$(sed -n "s/.*vendor id='\(0x[0-9a-f]*\)'.*/\1/p" <<<"$xml")"
    p="$(sed -n "s/.*product id='\(0x[0-9a-f]*\)'.*/\1/p" <<<"$xml")"
    b="$(sed -n "s/.*address bus='\([0-9]*\)'.*/\1/p" <<<"$xml")"
    d="$(sed -n "s/.*device='\([0-9]*\)'.*/\1/p" <<<"$xml")"
    if [[ "$1" == attach-device ]]; then
      echo "$(ts) ATTACH ${v#0x}:${p#0x}@$b:$d" >>"$T/calls"
      [[ -e "$T/fail-attach" ]] && exit 1
      echo "$v $p $b $d" >>"$T/attached"
    else
      echo "$(ts) DETACH ${v#0x}:${p#0x}@$b:$d" >>"$T/calls"
      grep -vxF "$v $p $b $d" "$T/attached" >"$T/attached.new" || true
      mv "$T/attached.new" "$T/attached"
    fi
    ;;
  event)
    echo "$(ts) virsh event" >>"$T/calls"
    exec tail -n 0 -f "$T/virsh.events"
    ;;
  *)
    echo "$(ts) virsh UNEXPECTED $*" >>"$T/calls"
    exit 1
    ;;
esac
EOF
  cat >"$T/bin/udevadm" <<'EOF'
#!/usr/bin/env bash
echo "$EPOCHREALTIME udevadm $*" >>"$T/calls"
echo $$ >"$T/udev.pid"
exec tail -n 0 -f "$T/udev.events"
EOF
  cat >"$T/bin/yq" <<'EOF'
#!/usr/bin/env bash
echo "$EPOCHREALTIME yq" >>"$T/calls"
exec "$REAL_YQ" "$@"
EOF
  cat >"$T/bin/jq" <<'EOF'
#!/usr/bin/env bash
echo "$EPOCHREALTIME jq" >>"$T/calls"
exec "$REAL_JQ" "$@"
EOF
  chmod +x "$T"/bin/*
}

# build_script [extra header lines]: the same assembly the Nix wrapper does.
build_script() {
  {
    echo '#!/usr/bin/env bash'
    echo 'set -euo pipefail'
    cat <<EOF
declare -A USB_DEVICES=(
  [ups]="0463:ffff"
  [zbt]="303a:831a"
  [coral1]="1a6e:089a"
  [coral2]="18d1:9302"
  [dongle]="1a86:55d4"
)
declare -A MANUFACTURERS=()
declare -A CALLBACKS=(
  [ups]="echo cb-ups >>$T/callbacks"
  [coral2]="echo cb-coral2 >>$T/callbacks"
)
VIRSH_DOMAIN="\${VIRSH_DOMAIN:-ha}"
SLEEP_INTERVAL="\${SLEEP_INTERVAL:-300}"
export LIBVIRT_DEFAULT_URI="qemu:///fake"
EOF
    cat "$LIB" "$LOGIC"
  } >"$T/script.sh"
}

add_dev() { # name vid pid bus dev [manufacturer]
  local d="$T/sys/bus/usb/devices/$1"
  mkdir -p "$d"
  echo "$2" >"$d/idVendor"
  echo "$3" >"$d/idProduct"
  echo "$4" >"$d/busnum"
  echo "$5" >"$d/devnum"
  if [[ -n "${6:-}" ]]; then echo "$6" >"$d/manufacturer"; fi
}
del_dev() { rm -rf "${T:?}/sys/bus/usb/devices/$1"; }
udev_event() { echo "UDEV  [$EPOCHREALTIME] $1 /devices/pci0000:00/0000:00:14.0/usb1/$2 (usb)" >>"$T/udev.events"; }

start_script() { # [args], env from caller
  PATH="$T/bin:$PATH" KVM_USB_SYSFS="$T/sys" KVM_USB_QEMU_RUN="$T/qemu" \
    SETTLE_INTERVAL="${SETTLE_INTERVAL:-1}" RETRY_INTERVAL="${RETRY_INTERVAL:-2}" \
    DEBOUNCE="${DEBOUNCE:-1}" \
    ${STRACE:+strace -f -qq -ttt -e trace=execve,clone,clone3,fork,vfork -o "$T/strace"} \
    bash "$T/script.sh" "${@:---loop}" >"$T/out" 2>&1 &
  SCRIPT_PID=$!
  wait_for "grep -q 'udevadm' '$T/calls' && grep -q 'virsh event' '$T/calls'" 5
  sleep 0.5
}

stop_script() {
  # under strace the script is a child of $SCRIPT_PID
  pkill -TERM -f "bash $T/script.sh" 2>/dev/null || true
  sleep 0.3
  if [[ -n "$SCRIPT_PID" ]] && kill -0 "$SCRIPT_PID" 2>/dev/null; then
    kill "$SCRIPT_PID" 2>/dev/null
    wait "$SCRIPT_PID" 2>/dev/null
  fi
  SCRIPT_PID=""
  pkill -f "tail -n 0 -f $T/" 2>/dev/null || true
}

teardown() {
  stop_script
  rm -rf "${T:?}"
}

wait_for() { # cmd timeout_s
  local i
  for ((i = 0; i < $2 * 20; i++)); do
    if eval "$1"; then return 0; fi
    sleep 0.05
  done
  return 1
}

n() { grep -c -- "$1" "$T/calls" || true; }
total_calls() { grep -vc -e 'virsh event' -e 'udevadm' "$T/calls" || true; }
attached_has() { grep -qxF "$1" "$T/attached"; }
out_has() { grep -q -- "$1" "$T/out"; }

timeline() { # print the call log relative to $1
  local t0="$1" ts rest
  while read -r ts rest; do
    if [[ "${ts%.*}" -ge "${t0%.*}" ]]; then
      printf '    +%5.1fs  %s\n' "$(bc -l <<<"$ts - $t0")" "$rest"
    fi
  done < <(grep -v -e ' yq$' -e ' jq$' "$T/calls")
}

# ---- tests ------------------------------------------------------------------

test_idle_is_free() {
  setup
  add_dev 1-2 0463 ffff 1 5 "Eaton"
  add_dev 1-3 303a 831a 1 6
  build_script
  start_script
  check "first pass attaches ups" wait_for "attached_has '0x0463 0xffff 1 5'" 5
  check "first pass attaches zbt" wait_for "attached_has '0x303a 0x831a 1 6'" 5
  check "callback ran once" wait_for "[[ \$(wc -l <'$T/callbacks') -eq 1 ]]" 3
  check "settled" wait_for "out_has 'in sync'" 5
  sleep 3 # follow-up check after the settling interval
  local before
  before="$(total_calls)"
  # events that do not concern us (a keyboard) and plain noise
  add_dev 1-9 046d c31c 1 9
  udev_event add 1-9
  udev_event bind 1-9
  udev_event add 1-9
  echo "event 'lifecycle' for domain 'ha': Suspended Paused" >/dev/null
  sleep 3.5
  check "no virsh/yq/jq call on unrelated USB events (before=$before)" \
    [ "$(total_calls)" = "$before" ]
  check "no attach/detach beyond the first two" [ "$(($(n ATTACH) + $(n DETACH)))" = 2 ]
  check "no 'Checking' spam in the log" bash -c "! grep -q Checking '$T/out'"
  check "start line logged once" [ "$(grep -c 'watching' "$T/out")" = 1 ]
  teardown
}

# Counts the processes the watchdog (and its stubs) spawned after $1.
spawns_after() {
  awk -v t="$1" '$1 > t && /(execve|clone3?|fork|vfork)\(/ && !/ = -1 / && !/CLONE_THREAD/ {c++} END {print c+0}' "$T/strace"
}

test_idle_zero_spawns() {
  command -v strace >/dev/null || { echo "  skip (no strace)"; return; }
  setup
  add_dev 1-2 0463 ffff 1 5
  add_dev 1-3 303a 831a 1 6
  build_script
  STRACE=1 start_script
  wait_for "out_has 'in sync'" 5
  sleep 3
  local mark
  mark="$(now)"
  add_dev 1-9 046d c31c 1 9
  local i
  for i in 1 2 3 4 5 6; do
    udev_event add 1-9
    sleep 0.3
    udev_event remove 1-9
    sleep 0.3
  done
  sleep 4
  check "(sanity: the trace sees spawns at all: $(spawns_after 0))" [ "$(spawns_after 0)" -gt 10 ]
  check "zero processes spawned while idle and receiving USB events ($(spawns_after "$mark"))" \
    [ "$(spawns_after "$mark")" = 0 ]
  teardown
}

test_safety_interval() {
  setup
  add_dev 1-2 0463 ffff 1 5
  build_script
  SLEEP_INTERVAL=2 start_script
  wait_for "out_has 'in sync'" 5
  sleep 6
  check "safety interval re-reads the XML (dumpxml=$(n dumpxml))" [ "$(n dumpxml)" -ge 3 ]
  check "...without touching the attached device" [ "$(($(n ATTACH) + $(n DETACH)))" = 1 ]
  check "one dumpxml, one yq, one jq per full check" \
    [ "$(n dumpxml)" = "$(n ' yq$')" ] && [ "$(n dumpxml)" = "$(n ' jq$')" ]
  teardown
}

test_replug() {
  setup
  add_dev 1-2 0463 ffff 1 5
  add_dev 1-3 303a 831a 1 6
  build_script
  start_script
  wait_for "out_has 'in sync'" 5
  sleep 2
  local t0
  t0="$(now)"
  del_dev 1-2
  udev_event remove 1-2
  sleep 0.2
  add_dev 1-2 0463 ffff 1 7
  udev_event add 1-2
  check "stale entry detached" wait_for "grep -q 'DETACH 0463:ffff@1:5' '$T/calls'" 4
  check "attached at the new address" wait_for "attached_has '0x0463 0xffff 1 7'" 4
  check "old address gone" bash -c "! grep -qxF '0x0463 0xffff 1 5' '$T/attached'"
  check "callback ran again" wait_for "[[ \$(wc -l <'$T/callbacks') -eq 2 ]]" 3
  check "zbt untouched" [ "$(grep -c '303a:831a' "$T/calls")" = 1 ]
  echo "  timeline (replug):"
  timeline "$t0" | tail -n +1 | sed -n '/DETACH\|ATTACH/p'
  # USB reset: same ID re-enumerates with a new device number, no unplug
  add_dev 1-3 303a 831a 1 8
  udev_event add 1-3
  check "re-enumeration without unplug is re-attached" wait_for "attached_has '0x303a 0x831a 1 8'" 4
  check "and the stale entry removed" wait_for "! attached_has '0x303a 0x831a 1 6'" 2
  teardown
}

test_remove_only() {
  setup
  add_dev 1-2 0463 ffff 1 5
  add_dev 1-3 303a 831a 1 6
  build_script
  start_script
  wait_for "out_has 'in sync'" 5
  sleep 2
  del_dev 1-3
  udev_event remove 1-3
  check "stale entry detached" wait_for "grep -q 'DETACH 303a:831a@1:6' '$T/calls'" 4
  sleep 3
  local a b
  a="$(total_calls)"
  sleep 5
  b="$(total_calls)"
  check "no loop after the removal ($a -> $b calls)" [ "$a" = "$b" ]
  check "no attach after removal" [ "$(n 'ATTACH 303a')" = 1 ]
  add_dev 1-3 303a 831a 1 9
  udev_event add 1-3
  check "later plug is attached" wait_for "attached_has '0x303a 0x831a 1 9'" 4
  teardown
}

test_domain_restart() {
  setup
  add_dev 1-2 0463 ffff 1 5
  add_dev 1-3 303a 831a 1 6
  build_script
  start_script
  wait_for "out_has 'in sync'" 5
  sleep 2
  : >"$T/attached" # the VM restarted: live hostdevs are gone
  echo 5151 >"$T/qemu/ha.pid"
  echo "event 'lifecycle' for domain 'ha': Started Booted" >>"$T/virsh.events"
  check "ups re-attached" wait_for "attached_has '0x0463 0xffff 1 5'" 5
  check "zbt re-attached" wait_for "attached_has '0x303a 0x831a 1 6'" 5
  check "lifecycle logged" out_has "lifecycle"
  teardown
}

test_ambiguous() {
  setup
  add_dev 1-2 0463 ffff 1 5
  add_dev 1-4 1a86 55d4 1 8
  add_dev 1-5 1a86 55d4 1 9
  build_script
  start_script
  check "unambiguous device attached" wait_for "attached_has '0x0463 0xffff 1 5'" 5
  sleep 5
  check "ambiguous device refused" [ "$(n 'ATTACH 1a86')" = 0 ]
  check "refusal logged" out_has "2 host devices match 1a86:55d4"
  check "refusal logged once" [ "$(grep -c 'host devices match' "$T/out")" = 1 ]
  del_dev 1-5
  udev_event remove 1-5
  check "attached once unambiguous" wait_for "attached_has '0x1a86 0x55d4 1 8'" 5
  teardown
}

test_coral() {
  setup
  add_dev 1-6 1a6e 089a 1 10
  build_script
  start_script
  check "coral attached as 1a6e:089a" wait_for "attached_has '0x1a6e 0x089a 1 10'" 5
  sleep 2
  echo "  --- A: remove and add in one burst"
  local t0
  t0="$(now)"
  del_dev 1-6
  udev_event remove 1-6
  sleep 0.3
  add_dev 1-6 18d1 9302 1 11
  udev_event add 1-6
  check "A: new ID attached" wait_for "attached_has '0x18d1 0x9302 1 11'" 4
  check "A: old entry detached" wait_for "! attached_has '0x1a6e 0x089a 1 10'" 2
  check "A: callback for the new ID" wait_for "grep -q cb-coral2 '$T/callbacks'" 2
  check "A: never ambiguous" bash -c "! grep -q 'host devices match' '$T/out'"
  timeline "$t0" | grep -E 'ATTACH|DETACH'
  sleep 3
  echo "  --- B: remove, add 3 s later"
  t0="$(now)"
  del_dev 1-6
  udev_event remove 1-6
  check "B: stale entry detached before the new device shows up" \
    wait_for "grep -q 'DETACH 18d1:9302@1:11' '$T/calls'" 3
  sleep 2.2
  add_dev 1-6 1a6e 089a 1 12
  udev_event add 1-6
  check "B: back on 1a6e:089a attached" wait_for "attached_has '0x1a6e 0x089a 1 12'" 4
  timeline "$t0" | grep -E 'ATTACH|DETACH'
  sleep 3
  echo "  --- C: re-enumeration right after the check (second burst 2.5 s later)"
  t0="$(now)"
  del_dev 1-6
  udev_event remove 1-6
  sleep 0.3
  add_dev 1-6 18d1 9302 1 13
  udev_event add 1-6
  sleep 2.5
  del_dev 1-6
  udev_event remove 1-6
  sleep 0.3
  add_dev 1-6 1a6e 089a 1 14
  udev_event add 1-6
  check "C: ends attached at the last address" wait_for "attached_has '0x1a6e 0x089a 1 14'" 5
  check "C: no stale entries left" wait_for "[[ \$(wc -l <'$T/attached') -eq 1 ]]" 3
  timeline "$t0" | grep -E 'ATTACH|DETACH'
  teardown
}

test_burst_debounce() {
  setup
  add_dev 1-2 0463 ffff 1 5
  build_script
  start_script
  wait_for "out_has 'in sync'" 5
  sleep 2
  local d0
  d0="$(n dumpxml)"
  del_dev 1-2
  add_dev 1-2 0463 ffff 1 6
  local i
  for i in 1 2 3 4 5 6; do
    udev_event remove 1-2
    udev_event add 1-2
    sleep 0.1
  done
  wait_for "attached_has '0x0463 0xffff 1 6'" 5
  sleep 3
  check "one detach" [ "$(n DETACH)" = 1 ]
  check "two attaches in total (initial + replug)" [ "$(n ATTACH)" = 2 ]
  check "few full checks for 12 events ($(($(n dumpxml) - d0)))" [ "$(($(n dumpxml) - d0))" -le 3 ]
  teardown
}

test_dumpxml_failure() {
  setup
  add_dev 1-2 0463 ffff 1 5
  touch "$T/fail-dumpxml"
  build_script
  start_script
  sleep 5
  check "nothing attached or detached while the XML is unreadable" \
    [ "$(($(n ATTACH) + $(n DETACH)))" = 0 ]
  check "failure logged" out_has "cannot read the XML"
  check "failure logged once" [ "$(grep -c 'cannot read the XML' "$T/out")" = 1 ]
  rm "$T/fail-dumpxml"
  check "recovers on the retry interval" wait_for "attached_has '0x0463 0xffff 1 5'" 6
  teardown
}

test_attach_failure_retried() {
  setup
  add_dev 1-2 0463 ffff 1 5
  touch "$T/fail-attach"
  build_script
  start_script
  sleep 6
  check "attach retried while failing, not in a tight loop (attaches=$(n ATTACH))" \
    [ "$(n ATTACH)" -ge 2 ] && [ "$(n ATTACH)" -le 6 ]
  rm "$T/fail-attach"
  check "attached once libvirt accepts" wait_for "attached_has '0x0463 0xffff 1 5'" 6
  teardown
}

test_leftover_entry_detached_only_if_stale() {
  setup
  add_dev 1-2 0463 ffff 1 5
  echo "0x0463 0xffff 1 5" >"$T/attached"
  echo "0x0463 0xffff 1 3" >>"$T/attached"
  build_script
  start_script
  check "leftover entry at an old address detached" wait_for "grep -q 'DETACH 0463:ffff@1:3' '$T/calls'" 5
  sleep 2
  check "the correct entry never detached" [ "$(n 'DETACH 0463:ffff@1:5')" = 0 ]
  check "and never re-attached" [ "$(n ATTACH)" = 0 ]
  teardown
}

test_correct_attachment_never_detached() {
  setup
  add_dev 1-2 0463 ffff 1 5
  add_dev 1-3 303a 831a 1 6
  printf '%s\n' "0x0463 0xffff 1 5" "0x303a 0x831a 1 6" >"$T/attached"
  build_script
  SLEEP_INTERVAL=2 start_script
  sleep 7
  echo "event 'lifecycle' for domain 'ha': Resumed Unpaused" >>"$T/virsh.events"
  udev_event add 1-2
  sleep 3
  check "already attached: no attach/detach in ~10 s of checks (dumpxml=$(n dumpxml))" \
    [ "$(($(n ATTACH) + $(n DETACH)))" = 0 ]
  teardown
}

test_watcher_death() {
  setup
  add_dev 1-2 0463 ffff 1 5
  build_script
  start_script
  wait_for "[[ -s '$T/udev.pid' ]]" 3
  kill "$(<"$T/udev.pid")"
  check "service exits when a watcher dies" wait_for "! kill -0 $SCRIPT_PID 2>/dev/null" 5
  local rc=0
  wait "$SCRIPT_PID" || rc=$?
  SCRIPT_PID=""
  check "with a failure status ($rc)" [ "$rc" -ne 0 ]
  teardown
}

test_oneshot() {
  setup
  add_dev 1-2 0463 ffff 1 5
  build_script
  PATH="$T/bin:$PATH" KVM_USB_SYSFS="$T/sys" bash "$T/script.sh" >"$T/out" 2>&1
  local rc=$?
  check "one-shot attaches and exits (rc=$rc, devices missing -> 1)" [ "$rc" = 1 ]
  check "attached" attached_has "0x0463 0xffff 1 5"
  check "no watchers started" [ "$(n udevadm)" = 0 ]
  check "result printed" out_has "is now attached"
  teardown
}

test_replug_tool_unchanged() {
  setup
  add_dev 1-2 0463 ffff 1 7
  echo "0x0463 0xffff 1 5" >"$T/attached"
  build_script
  # the manual tool: lib + replug_id, no watchdog
  {
    sed -n '1,/^export LIBVIRT/p' "$T/script.sh"
    cat "$LIB"
    echo 'replug_id 0463:ffff'
  } >"$T/replug.sh"
  PATH="$T/bin:$PATH" KVM_USB_SYSFS="$T/sys" bash "$T/replug.sh" >"$T/out" 2>&1
  check "replug detaches the old and attaches the new address" \
    attached_has "0x0463 0xffff 1 7"
  check "...exactly one detach and one attach" [ "$(n DETACH)" = 1 ] && [ "$(n ATTACH)" = 1 ]
  teardown
}

# ---- main -------------------------------------------------------------------

main() {
  local t
  local -a tests=("$@")
  if [[ ${#tests[@]} -eq 0 ]]; then
    mapfile -t tests < <(declare -F | awk '$3 ~ /^test_/ {print $3}')
  fi
  for t in "${tests[@]}"; do
    echo "== $t"
    "$t"
  done
  echo
  if [[ "$FAILS" -eq 0 ]]; then
    echo "ALL PASSED"
  else
    echo "$FAILS FAILED"
    return 1
  fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "$@"
fi
