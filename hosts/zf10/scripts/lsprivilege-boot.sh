#!/bin/sh
# Run once after boot. An interrupted or failed attempt disables later runs;
# delete ~/.local/state/lsprivilege/disabled to opt in again.
set -eu
# TermuxService sets PATH=$PREFIX/bin only and injects LD_LIBRARY_PATH/LD_PRELOAD.
unset LD_LIBRARY_PATH LD_PRELOAD
export PATH="/system/bin:/system/xbin:${PATH:-}"

state="$HOME/.local/state/lsprivilege"
assets="$HOME/.local/share/lsprivilege"
mkdir -p "$state"
boot_id=$(cat /proc/sys/kernel/random/boot_id)
previous_boot=$(cat "$state/last-boot" 2>/dev/null || true)

# A duplicate broadcast must not start a second exploit in this boot.
[ "$previous_boot" != "$boot_id" ] || exit 0
if [ -f "$state/pending" ]
then
  mv "$state/pending" "$state/disabled"
  rmdir "$state/lock" 2>/dev/null || true
  exit 0
fi
[ ! -e "$state/disabled" ] || exit 0
mkdir "$state/lock" 2>/dev/null || exit 0
trap 'rmdir "$state/lock" 2>/dev/null || true' EXIT

profile="$assets/$(uname -r).bin"
if [ ! -x "$assets/lsprivilege" ] || [ ! -f "$profile" ]
then
  printf '%s\n' 'No binary or matching kernel profile; automatic root disabled.' > "$state/disabled"
  exit 1
fi

printf '%s\n' "$boot_id" > "$state/last-boot"
printf '%s\n' 'An attempt was interrupted or failed.' > "$state/pending"
sync
sleep 30
if "$assets/lsprivilege" --load-prebuilt-profile "$profile" > "$state/last-run.log" 2>&1 \
  && [ "$(su -c 'id -u' 2>/dev/null)" = 0 ]
then
  rm "$state/pending"
else
  mv "$state/pending" "$state/disabled"
  exit 1
fi

# vim: set ft=sh et ts=2 sw=2 :
