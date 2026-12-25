# nixpp gotchas

Traps that have cost time when upgrading phones. Read before starting or
checking upgrades from the workstation.

## Starting and checking upgrades over SSH

- `pgrep -f "nixpp upgrade"` inside an `ssh` command matches that command's
  own shell, because the words are in its command line. Use
  `pgrep -f "[n]ixpp upgrade"` in a command that does not otherwise contain
  them.
- A guard and the start in one command
  (`ssh HOST 'pgrep -f "[n]ixpp upgrade" || nohup nixpp upgrade ...'`) always
  contains the words, so every phone reports "already upgrading" and none
  starts (2026-12-21). Send such a script on stdin, where it never appears in a
  command line: `ssh HOST 'bash -s' < upgrade.sh`.
- The same self-match applies to `pkill -f`: it kills its own SSH session.
- A shared SSH connection (`ControlMaster`) opened before the switch stays in
  the old system (its `/etc`, `authorized_keys`, PATH) for as long as it is
  used. Run `ssh -O exit HOST` after the switch and poll with
  `-o ControlPath=none`.

## Flake references and caches

- `--flake github:pschmitt/nixos-config/<sha>` needs the full 40-character
  hash (`git rev-parse`). The `github:` fetcher treats a short one as a branch
  name and fails with `HTTP error 422` from
  `api.github.com/.../commits/<short>`.
- Nix caches what `github:…/main` resolves to for about an hour. `--rworker`
  upgrades refresh it; otherwise pass the exact commit.
- When copying a closure by hand, use `nix --refresh copy --from <cache store>`.
  Without `--refresh`, a cached "not in cache" answer makes Nix report that no
  substituter can build the path.

## Leases and the controller

- Never run `--rworker` upgrades while the controller host
  (`lease.controller`) is being deployed. Its switch ends leases (exit status
  255, "Broken pipe") and refuses new ones ("the runner lease ended"). Check
  Concord for its `deploy:<host>` claim and wait until no
  `switch-to-configuration` runs.
- For the same reason, never redeploy the controller while a phone copies
  through its relay ("Software caused connection abort").

## Activation

- **"Existing file ... would be clobbered":** Home Manager found an unmanaged
  file where it wants a link. Run `nixpp recover` (the failed activation
  leaves a journal and blocks the next switch), then repeat the command with
  `--backup` (or `--backup=EXT`): the file moves to `<file>.nixpp.bak`, nothing
  is deleted. Works on `upgrade`, `fetch latest`, `rebuild` and `switch`. Do
  not move files by hand.
- A switch that sits on "check" for minutes is the thorough runtime check
  (about 4 minutes on mp4's slow eMMC; `system.thoroughCheck = true` in a
  host's `system.nix`; termuxpp `docs/en/nix-activation.md`). The native nixpp
  only picks up the setting from the next switch on.
- **"invalid native controller response" at the end of a switch:** the native
  controller closed the connection before it answered (it restarted or died).
  nixpp then asks the new controller and reports a failure only if that one
  does not confirm the switch. The phone can be left in between: guest commands
  already come from the new system while `nixpp status` and the native prefix
  still have the old one. Seen on mp4 (2026-12-24) after all acceptance checks
  had passed, with RAM and swap nearly full; the cause was not found, and
  Android had not recorded an app kill (`dumpsys activity exit-info`).
  Since 2026-12-25 nixpp recovers and switches again once by itself; the steps
  below are for an older nixpp, or when that second try is interrupted too.
  1. Look first: `system-pending.json` in
     `/data/data/dev.pschmitt.termux/files/home/.local/share/termuxpp-nix`
     means that the activation is unfinished; `system-control.log` next to it
     shows how far it got.
  2. Run `nixpp recover`, then `nixpp switch NAME`, where NAME is
     `after.current` in that file. The system is already on the phone, so this
     needs no lease or download.
  3. Check that `system-pending.json` is gone, `nixpp status` shows the new
     generation, and a native program is new too, for example
     `nixpp login --outer -- rbw --version`.
