#!/usr/bin/env bash
# su for the Nix guest: hand the call to the device's root su on the native
# Android side. Android executables cannot run under the guest's seccomp
# launcher, and Magisk's su daemon refuses requests made from inside it, so
# `nixpp enter --outer` runs su outside the guest. All arguments, --help
# included, go to the Android su unchanged.

# Root frameworks put su in different places: Magisk mounts it into
# /debug_ramdisk, /sbin or a bin directory of PATH (here /product/bin, which
# the native PATH lacks). KernelSU and APatch hook /system/bin/su in the
# kernel without a file, so the fallback lets the native PATH resolve it.
SU_CANDIDATES=(
  /debug_ramdisk/su
  /sbin/su
  /product/bin/su
  /system/bin/su
  /system/xbin/su
)

find_su() {
  local candidate
  for candidate in "${SU_CANDIDATES[@]}"
  do
    if [[ -e "$candidate" ]]
    then
      echo "$candidate"
      return 0
    fi
  done
  echo su
}

main() {
  local su_bin
  su_bin="$(find_su)"
  # The native side preloads TermuxPP's exec redirect library from the app's
  # data directory, which a shell as another user (su shell) cannot read.
  exec nixpp enter --outer -- /system/bin/env -u LD_PRELOAD "$su_bin" "$@"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
