# Run the emulator on an AVD that is rewritten from the Nix config on every
# start; the user data next to it stays.
export ANDROID_AVD_HOME="${HOME}/avd"
avd_dir="${ANDROID_AVD_HOME}/droid.avd"

mkdir -p "$avd_dir"
install -m 0644 "$AVD_CONFIG" "${avd_dir}/config.ini"
printf '%s\n' \
  "avd.ini.encoding=UTF-8" \
  "path=${avd_dir}" \
  > "${ANDROID_AVD_HOME}/droid.ini"
# Left behind when the emulator was killed.
rm -rf "${avd_dir}"/*.lock

read -r adb_public_key _ < "$ADB_PUBLIC_KEY_FILE"

args=(
  -avd droid
  -port 5554
  -no-window
  -no-audio
  -no-boot-anim
  -no-snapshot
  -no-metrics
  -gpu swiftshader
  # The default allocator crashes screenshots and video encoding with software
  # rendering ("Assertion failed: ... hasReadColorBufferDma").
  -feature Minigbm
  # Keep it from starting an adb server with a key of its own.
  -adb-path "$TRUE_BIN"
  -append-userspace-opt "androidboot.qemu.adb.pubkey=${adb_public_key}"
)

if [[ -n "${RAMDISK:-}" ]]
then
  args+=(-ramdisk "$RAMDISK")
fi

# Must stay last: everything after -qemu goes to QEMU. A reboot from inside
# Android leaves screenshots and video black, so exit instead and let systemd
# start the emulator afresh.
args+=(-qemu -no-reboot)

exec "${ANDROID_HOME}/emulator/emulator" "${args[@]}"
