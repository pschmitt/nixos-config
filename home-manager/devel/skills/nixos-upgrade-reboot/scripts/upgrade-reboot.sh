#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2029 # remote snippets expand on the target, by design
# Upgrade one host, then reboot it only if a new kernel is pending and the
# LUKS unlock controller holds a fresh signed initrd baseline; verify after.
#
# Usage: upgrade-reboot.sh [--no-start] [--controller HOST] HOST
#   --no-start      do not start nixos-upgrade (watch a run already started)
#   --controller    host running luks-ssh-unlock-<HOST>.service (default: local)
#
# Prints one "HOST: ..." line per stage; exits non-zero when it left the host
# alone (failed upgrade, no fresh baseline, unreachable after reboot).
set -euo pipefail

start=1
controller=
while (($#)); do
  case $1 in
    --no-start) start=; shift ;;
    --controller) controller=$2; shift 2 ;;
    -*) echo "unknown option: $1" >&2; exit 2 ;;
    *) break ;;
  esac
done
host=${1:?usage: upgrade-reboot.sh [--no-start] [--controller HOST] HOST}

ssh_opts=(-o BatchMode=yes -o ConnectTimeout=10)
on_host() { ssh "${ssh_opts[@]}" "$host" "$@"; }
on_ctl() {
  if [[ -z $controller ]]; then bash -c "$1"; else ssh "${ssh_opts[@]}" "$controller" "$1"; fi
}
say() { echo "$host: $*"; }
unit_state() { on_host 'systemctl show nixos-upgrade.service -p ActiveState --value' 2>/dev/null || true; }

if [[ -n $start ]]; then
  state=$(unit_state)
  if [[ $state == active || $state == activating ]]; then
    say "upgrade already running, watching it"
  else
    on_host 'sudo -n systemctl start --no-block nixos-upgrade.service'
    say "upgrade started"
    sleep 20
  fi
fi

for _ in $(seq 1 240); do
  state=$(unit_state)
  [[ -n $state && $state != active && $state != activating ]] && break
  sleep 20
done
[[ $state == active || $state == activating ]] && { say "upgrade still running after 80 min, left alone"; exit 1; }

# One field per line: empty timestamps must not shift the other fields.
mapfile -t info < <(on_host '
  systemctl show nixos-upgrade.service -p Result --value
  ts=$(systemctl show nixos-upgrade.service -p InactiveEnterTimestamp --value)
  if [ -n "$ts" ]; then date -d "$ts" +%s; else echo 0; fi
  if [ "$(readlink -f /run/booted-system/kernel)" != "$(readlink -f /run/current-system/kernel)" ]; then echo pending; else echo none; fi
  readlink -f /run/current-system/kernel | sed "s|.*-linux-||;s|/.*||"')
result=${info[0]} done_ts=${info[1]} kernel=${info[2]} kver=${info[3]}
say "upgrade result=$result kernel=$kernel ($kver)"
[[ $result == success ]] || { say "upgrade not successful, no reboot"; exit 1; }
[[ $kernel == pending ]] || { say "no new kernel, no reboot needed"; exit 0; }
((done_ts > 0)) || { say "cannot read upgrade completion time, no reboot"; exit 1; }

# Fresh signed baseline: the controller's push receiver logs it per target, and
# the checksum file sits under INITRD_CHECKSUM_DIR/<SSH_HOSTNAME>/. A baseline
# pushed during activation (shortly before the unit went inactive) counts.
env_file=/etc/luks-ssh-unlock/$host.env
since=$((done_ts - 900))
fresh=
for _ in $(seq 1 45); do
  check=$(on_ctl '
    f='"$env_file"'
    dir=$(sudo -n sed -n "s/^INITRD_CHECKSUM_DIR=//p" "$f" | tr -d "\"")
    name=$(sudo -n sed -n "s/^SSH_HOSTNAME=//p" "$f" | tr -d "\"")
    [ -n "$dir" ] && [ -n "$name" ] || { echo "noenv"; exit 0; }
    m=$(sudo -n stat -c %Y "$dir/$name/initrd-checksum/checksum" 2>/dev/null || echo 0)
    sig=$(sudo -n test -s "$dir/$name/initrd-checksum/checksum.sig" && echo sig || echo nosig)
    rx=$(journalctl -t "luks-ssh-unlock-push-'"$host"'" --since "@'"$since"'" -q --no-pager -g "Received signed initrd baseline" | wc -l)
    echo "$m $sig $rx"') || check=unreachable
  case $check in
    noenv) say "controller has no $env_file; pass --controller, no reboot"; exit 1 ;;
    unreachable) ;;
    *)
      read -r mtime sig rx <<<"$check"
      if ((mtime >= since)) && [[ $sig == sig ]] && ((rx > 0)); then fresh=$mtime; break; fi
      ;;
  esac
  sleep 20
done
[[ -n $fresh ]] || { say "no fresh signed initrd baseline on the controller, NOT rebooting"; exit 1; }
say "fresh signed baseline at $(date -d "@$fresh" +%T); rebooting"

on_host 'sudo -n systemctl reboot' >/dev/null 2>&1 || true
sleep 60
for _ in $(seq 1 60); do
  # Post-boot SSH may first meet the initrd host key; keep strict checking.
  if out=$(on_host '
      echo "$(hostname) $(uname -r)"
      [ "$(readlink -f /run/booted-system/kernel)" = "$(readlink -f /run/current-system/kernel)" ] && echo match || echo MISMATCH
      timeout 300 systemctl is-system-running --wait 2>/dev/null || true
      systemctl --failed --no-legend --plain | awk "{print \$1}" | tr "\n" " "' 2>/dev/null); then
    say "back: $(tr '\n' ' ' <<<"$out")"
    exit 0
  fi
  sleep 15
done
say "NOT reachable 16 min after reboot"
exit 1
