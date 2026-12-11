# The native prefix (outer layer)

The app's native prefix (`/data/data/dev.pschmitt.termux/files/usr`) is the
slim outer environment: no Termux packages, bash, dpkg or APT. What lives
where, how nixpp keeps it current after a switch (`system.nativePrefix`,
the install record, `<file>.nixpp.bak`, the daemon log) and the rule that
prefix scripts use a `#!/system/bin/sh` shebang: termuxpp
[`docs/en/nix-native-prefix.md`](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-native-prefix.md).

Owners, for the slimming below: `bin/nixpp`, `bin/nixpp-setup`, `bin/rbw`,
`bin/rbw-agent`, `share/nixpp/*`, `share/licenses/rbw/LICENSE` and
`etc/nixpp/setup.conf` belong to nixpp (`system.nativePrefix`); `bin/tpp` (a
link into the APK), `share/tpp/*`, the tpp completions, `libexec/termux-api*`,
`libexec/termux-callback`, `etc/termux/termux.env` and `var/lib/tpp/*` to the
app; `etc/tls/cert.pem` and `bin/sh` to the bootstrap. Keep all of them.

## Slim an old prefix in place

A phone enrolled with the old upstream-based bootstrap still has the Termux
packages in its prefix. Clearing the app's data would wipe the whole guest
(several GB of store and home); instead prune the prefix in place, with the
device claim held:

1. Back up the prefix and the native dotfiles that point into it to the
   workstation: from the guest,
   `cd /data/data/dev.pschmitt.termux/files && tar -cf - --exclude=usr/tmp usr home/.termux home/.config/termux home/.config/termuxpp home/bin`
   piped over SSH into `zstd` under `~/Backups/termuxpp/HOST/` (mode 0600).
2. Check what still runs from the prefix (only `nixpp` should:
   `readlink /proc/*/exe`), and which native-home links point into it:
   `shell` in `~/.termux`, `~/.config/termux` and `~/.config/termuxpp`
   (a dangling one breaks `tpp-adb-shell`), old yadm helpers in `~/bin` with a prefix bash shebang.
3. Move every prefix file outside the owners above into
   `files/usr.pruned` (same filesystem, so `mv` is a rename), delete empty
   directories, recreate `bin`, `lib`, `tmp` and link `bin/sh` to
   `/system/bin/sh`. Move the stale native-home links aside too. Moving about
   30,000 files through the guest takes 20 to 30 minutes: run it in the
   background.
4. Restart the native controller if its environment still preloads a
   pruned library: a controller first started from an old Termux login keeps
   `LD_PRELOAD=…/usr/lib/libtermux-exec.so` across its self-restarts, and
   every native command then fails with `CANNOT LINK EXECUTABLE
   "/system/bin/sh"` (a switch fails its candidate check). Check with
   `tr '\0' '\n' < /proc/PID/environ | grep LD_PRELOAD` for the
   `nixpp --runtime … serve` process; kill it, and the app's watchdog
   starts a clean one within about two minutes (SSH drops meanwhile). nixpp
   from termuxpp c6e55734 on drops missing preload entries itself.
5. Verify: a new app session enters the guest, SSH works, `nixpp status`,
   `tpp battery`, `tpp-adb-shell -- true`, and the daemon log shows no new
   errors after the next switch. Then delete `files/usr.pruned`.
