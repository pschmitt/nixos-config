# Guest launcher updates

How a generation ships the launcher and why its syscall stub must sit at the
runtime's original address: termuxpp
[`docs/en/nix-native-prefix.md`](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-native-prefix.md#launcher-updates).
`system.launcherStub` is set per host (default `0x1000005690`; p11
`0x10000056e0`). For a newly enrolled host, read the address with `nm` on the
runtime's launcher (`allow_start`) before shipping a launcher. A launcher with
a moved stub kills every new process with SIGSYS ("invalid system call")
while the daemon and existing sessions keep running.

## Recover a broken launcher

Symptoms: every new guest program dies with "invalid system call", sshd is
gone and `svc supervise` restarts in a loop. An open guest session still runs
zsh builtins, so put the APK's launcher back without starting a program
(`zsh/files` has no `cp`):

```zsh
zmodload zsh/files zsh/mapfile &&
  mapfile[/run/nixpp-runtime/.l]=$mapfile[/android/data/data/dev.pschmitt.termux/files/usr/share/nixpp/launcher] &&
  chmod 700 /run/nixpp-runtime/.l &&
  mv -f /run/nixpp-runtime/.l /run/nixpp-runtime/launcher
```

Without SSH, type it into the app's terminal with
`adb shell "input text '...'"` (spaces as `%s`, one line) and read the result
from `adb exec-out screencap -p`. Then switch to a generation whose
`native/launcher` fits; otherwise the next daemon start installs the broken
one again.
