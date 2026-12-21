---
name: nixpp
description: Use when enrolling (setting up from scratch) a TermuxPP phone with `nixpp setup`, or upgrading, inspecting, rolling back or debugging the Nix guest system on a TermuxPP phone with `nixpp` (status, generations, upgrade, rebuild, doctor, gc, recover), when deploying a nixos-config or termuxpp change to the phones, or when a phone's guest system is stale or broken after an upgrade.
---

# nixpp

`nixpp` manages the declarative Nix guest system of a TermuxPP phone. The guest
system is `termuxppConfigurations.<host>.system` in nixos-config; its modules
and the `nixpp` code live in the termuxpp repository (`nix/`, `pkgs/nixpp`),
consumed by nixos-config through its `termuxpp` flake input. Background and the
full command reference: termuxpp `docs/en/nix-system.md` and
`docs/en/nixpp-cli.md` (also `nix-activation.md`, `nix-services.md`,
`nix-builds.md`); hosts, private settings and build commands: nixos-config
`docs/termuxpp/README.md` and `docs/termuxpp/system.md`. App builds and the
fork itself are the `termuxpp` skill.

## Reach the guest

- Every change on a phone needs the exclusive Concord claim `android:<device>`
  in the nixos-config workspace first (`adb` skill, private `brkn-infra`
  android reference). Read-only `nixpp status` may run without it.
- Use the guest's SSH server: the phones have SSH aliases (see the private
  `brkn-infra` android reference). Run non-interactive commands with
  `ssh -o BatchMode=yes HOST 'nixpp status'`.
- Without SSH (another network, sshd gated by Wi-Fi), use
  `tpp-adb-shell --serial SERIAL -- COMMAND` over ADB. Connect a Wi-Fi ADB
  device first with `zsh -lc 'zhj adb::connect HOST'`.

`su`, `sudo` and `reboot` in the guest on a rooted device: see
[references/root.md](references/root.md).

## Inspect

```sh
nixpp status            # active and previous generation (JSON with --json)
nixpp generations       # all retained generations
nixpp df                # closure sizes, exclusive sizes and deduplicated total
nixpp doctor            # native controller, store, builders, signed cache pin
nixpp diff              # closure diff previous -> current
cat /etc/nixpp/upgrade.json   # flake, host and cache the upgrade uses
```

## Deploy a change to the phones

1. Push the change: to termuxpp `main` for nixpp or helper code, to
   nixos-config for the guest configuration.
2. For termuxpp changes, bump the input in nixos-config
   (`nix flake lock --update-input termuxpp`), check that only that input moved,
   commit `flake.lock` by path and push (`deploy` skill, steps 1-4). When the
   lock was updated on a worker, carry over only its `termuxpp` node
   (`jq '.nodes.termuxpp'`) into the current local `flake.lock`, never the
   whole file: other agents bump inputs meanwhile, and a copied lock silently
   reverts their bumps.
3. Upgrade each phone (both work in parallel):
   - **Published system (default):** `nixpp upgrade`. It installs the system
     that nixos-config CI built and pinned for the host in the signed cache;
     no evaluation or build on the phone. Only works once CI has published
     the pushed commit; `nixpp upgrade --dry-run` shows whether it has.
   - **Uncached ARM Rust builds:** If the guest closure must compile an
     `aarch64-linux` Rust package (for example a newly pinned `rworker`), use
     the `circus-build` skill to find or queue the exact revision's guest
     system build on a native ARM64 worker, verify the assigned builder, then
     upgrade from the signed cache. An x86 builder can advertise
     `aarch64-linux` through emulation; Rust builds there have repeatedly added
     tens of minutes to phone deployments.
   - **Without waiting for CI:** `nixpp upgrade --remote-eval` evaluates and
     builds the configured flake on the first reachable configured builder and
     switches; `nixpp upgrade --rworker` does the same on a leased native ARM
     (`gh-aarch64`) runner (the `lease` section of `/etc/nixpp/upgrade.json`,
     the phone's own key, no mesh; the nightly job's path) and fails instead of
     installing an older system. Both imply `--build`; the builders route does
     not guarantee a native ARM builder (termuxpp `docs/en/nixpp-cli.md`). Nix
     caches what `github:…/main` resolves to for about an hour (`--rworker`
     upgrades refresh it); pass
     `--flake github:pschmitt/nixos-config/<sha>` for an exact commit.
     `<sha>` must be the full 40-character hash (`git rev-parse`): the
     `github:` fetcher takes a short one for a branch name and fails with
     `HTTP error 422` from `api.github.com/.../commits/<short>`.
   - **Built elsewhere (an rworker, by hand):** push the closure with
     `niks3 push` (worker tokens cannot move the `gh-main-*` pins), then on the
     phone copy it with `nix --refresh copy --from <cache store>`, using the
     store, credentials and keys from `/etc/nixpp/upgrade.json`, and run
     `nixpp prepare PATH` and `nixpp switch NAME`. Without `--refresh` a
     cached "not in cache" answer makes Nix report that no substituter can
     build the path.
   - `--rworker` on several phones at once works, one lease each. Never while
     the controller host (`lease.controller`) is deployed: its switch ends
     leases (exit status 255, "Broken pipe") and refuses new ones ("the runner
     lease ended"). Check Concord for its `deploy:<host>` claim and wait until
     no `switch-to-configuration` runs.
   - To upgrade the phones from here, start each in the background:
     `ssh HOST 'nohup nixpp upgrade --rworker --flake github:pschmitt/nixos-config/<sha> >/dev/null 2>&1 < /dev/null &'`.
     nixpp logs every upgrade and rebuild to `~/.local/state/nixpp/upgrade.log`
     and shows its progress in an Android notification (older nixpp: neither,
     poll `pgrep -c -f "[n]ixpp upgrad"`); `nixpp logs` prints the
     log, `nixpp logs -f` follows it until the upgrade ends (`ok system
     switched` or an error); `rworker logs -f` shows the worker's build.
     A second concurrent upgrade is refused. In your
     own checks, `pgrep -f "nixpp upgrade"` in the same `ssh` command matches
     its own shell; use `pgrep -f "[n]ixpp upgrade"` in a command that does
     not contain the words otherwise; a guard plus the start always does
     (no phone starts), so send that script on stdin: `ssh HOST 'bash -s' < x.sh`.
   - Never build on the phone or the workstation: no plain `--build` without
     `--rworker` unless remote builders are configured (`--max-jobs 0`).
   - **"Existing file ... would be clobbered":** Home Manager found an
     unmanaged file where it wants a link. Run `nixpp recover` (the failed
     activation leaves a journal and blocks the next switch), then repeat the
     command with `--backup` (or `--backup=EXT`): the file moves to
     `<file>.nixpp.bak`, nothing is deleted. Works on `upgrade`, `fetch latest`,
     `rebuild` and `switch`. Do not move files by hand.
4. Verify with `nixpp status`: a new current generation with today's date.
   Release the device claim afterwards. A shared SSH connection
   (`ControlMaster`) opened before the switch stays in the old system (its
   `/etc`, `authorized_keys`, PATH) as long as it is used: run
   `ssh -O exit HOST` after the switch, and poll with `-o ControlPath=none`.

A switch that sits on "check" for minutes is the thorough runtime check (about
4 minutes on mp4's slow eMMC; `system.thoroughCheck = true` in a host's
`system.nix`; termuxpp `docs/en/nix-activation.md`). The native nixpp only
picks up the setting from the next switch on.

The nightly job (`termuxpp-nightly-update`, Wi-Fi and charging only; see
nixos-config `docs/termuxpp/README.md`) runs `nixpp upgrade --rworker` through
the controller's restricted `phone-rworker` account and never installs an older
system. `termuxpp-nightly-update --check` shows its readiness without
activating anything. Its log is `~/.local/state/termuxpp-nightly/last-run.log`;
a run killed outright (no `Result:` line) is kept as `killed-run.log`, and
`adb shell dumpsys activity exit-info dev.pschmitt.termux` gives Android's
reason (for example `MemoryLimiter:AnonSwap`, in the phone's local time).
Phones are on neither NetBird nor Tailscale: anything that needs a mesh route
to an OpenStack worker fails there ("does not accept SSH").

### The Android executables build on aarch64

The whole guest system builds on a native ARM lease or Circus ARM builder with
no x86_64 prerequisite (termuxpp `docs/en/nix-builds.md`). A "platform
mismatch" asking for `x86_64-linux` means an x86_64 package crept back into the
closure: find it with the derivation listing in that page, not by building on
an x86_64 worker.

### Launcher and native prefix

Generations ship the guest launcher and the slim native prefix (never `apt`).
Read [references/launcher.md](references/launcher.md) before changing the
launcher, enrolling a host, or on "invalid system call"; read
[references/outer-layer.md](references/outer-layer.md) before adding a file to
`system.nativePrefix`, when a prefix file is not updated, or to slim an old
prefix in place.

## Build the phone artifacts

Build on rworkers, never on the workstation or a phone, and push every result
with `nix path-info -r PATH | niks3 push --stdin`. The procedures live in the
docs; follow them instead of improvising:

- Guest systems (p11, zf10, mp4, px5): nixos-config `docs/termuxpp/system.md`, "Build
  on a native aarch64 rworker" (on a `gh-aarch64` lease); generic procedure:
  termuxpp `docs/en/nix-builds.md`.
- Bootstrap zip and debug APK: termuxpp `docs/en/aarch64-bootstrap.md`
  (`termuxpp-outer-bootstrap` from the termuxpp flake with nixos-config's
  `termuxpp-setup-conf` as `setupConfig`; Gradle in the Android dev shell on an
  OpenStack worker with `--disk 250`). Check that the APK embeds the new zip
  (`libtermux-bootstrap.so` contains its bytes). Such APKs and zips carry the
  private setup config: keep them 0600 and local.

On a `gh-aarch64` lease Nix uses a chroot store: a path printed by
`nix build` exists only inside `nix shell`/`nix develop` there. Copy a file
out with `nix shell PKG -c sh -c 'cp "$(readlink -f "$(command -v X)")" ~/X'`.

## Enroll a phone from scratch

`nixpp setup` is the only enrollment path (it replaced yadm-init, which is
archived). Clearing the app's data wipes the native prefix and the whole guest:
only with the user's explicit approval for that device.

**Fastest: from an offline archive.** With a TermuxPP build that has the
archive drop (versionCode 1001 or later), one command on the workstation sets
the phone up: `nixpp archive install --host HOST --serial SERIAL --clear`
(`--clear` clears the app's data, so it needs the same approval). It exports an
encrypted archive (system closure, bootstrap packages, secrets, dotfiles), pushes
it with a generated passphrase into `/sdcard/Android/data/dev.pschmitt.termux/`
and starts the app; the first-start card decrypts it and installs the whole
system (*Install the system*, with a store-path progress bar), so the first
session opens in the user's configuration with no Bitwarden login or lease.
Build and push the host's system for the current `main` first and pass it with
`--system PATH`. Push over USB (a 1.8 GiB archive takes about 11 minutes over
Wi-Fi ADB). The host's SOPS files must list the guest's age key (from
`pschmitt@HOST`) as a recipient, or activation fails in
`sops-install-secrets`. Details: termuxpp `docs/en/nixpp-cli.md`, "Install a
phone from an archive". The steps below are the network path.

1. Install a debug APK whose aarch64 bootstrap is the slim outer
   environment (termuxpp's `termuxpp-outer-bootstrap`: nixpp, `nixpp-setup`,
   rbw, the seed, no Termux packages) with the private
   `etc/nixpp/setup.conf` (controller as an FQDN, its host key, cache
   store/keys/pin URL, `ssh_inputs`, `user`, `email`, `dotfiles_repo`).
   That file is generated, never kept by hand: nixos-config's
   `packages.<system>.termuxpp-setup-conf` renders it from
   nixos-config-private's `lib.termuxppSetup`; pass it as
   `termuxpp-outer-bootstrap.override { setupConfig = ...; }` (on an x86_64
   worker). Recipe: termuxpp `docs/en/aarch64-bootstrap.md`, "The slim
   outer environment". Reinstalling (`adb install -r`) does not re-extract
   the prefix, so a changed `nixpp` or `setup.conf` needs a cleared app (fresh
   bootstrap) or an env override such as `NIXPP_SETUP_CONTROLLER`.
2. Let the first-start bootstrap finish (the prompt is the seed guest,
   `(nix) nix:~$`; red `path ... is not valid` gcroot lines are noise).
3. Stage the Bitwarden login without typing it:
   `zsh -lc 'zhj adb::nixpp-setup -d SERIAL --host HOST'` (reads the
   master password and TOTP of the user's own `bitwarden.com` entry from rbw,
   writes a 0600 single-use secrets file over adb stdin). The TOTP is fresh for ~30 s:
   stage it and type the setup command in the same step (a stale code makes
   rbw ask for a fresh one at a terminal prompt you cannot fill safely:
   Ctrl-C, delete the secrets file, stage again).
4. In the session (the seed guest hands `nixpp setup` to the native side):
   `nixpp setup --host HOST --secrets-file /data/data/dev.pschmitt.termux/files/home/.nixpp-setup-secrets`.
   It logs into Bitwarden (or reuses an unlocked agent and syncs), leases a
   `gh-aarch64` rworker with the phone's key `pschmitt@HOST`, builds the
   latest `--flake` there (private inputs over `git+ssh`; the S3 cache
   applies), copies, activates and clones the dotfiles. `--published`
   installs the CI-pinned system instead. Re-running resumes.
5. Open a new session (exit the seed session) and check `nixpp status`.

A "platform mismatch" on the lease: see
[The Android executables build on aarch64](#the-android-executables-build-on-aarch64).
Before a setup or upgrade test, build and push the host's system for the
current `main` (nixos-config `docs/termuxpp/system.md`): the phone then copies
from the signed cache instead of through the controller relay. Never redeploy
the controller host while a phone copies through its relay: the switch cuts the
connection ("Software caused connection abort") and the run fails.

## Recover

- `nixpp rollback` activates the retained previous generation.
- `nixpp recover` restores the generation recorded before an interrupted
  activation. A failed activation (for example Home Manager refusing to
  clobber an existing file) needs it before the next switch; then retry with
  `--backup`. If the error says `<file>.EXT` "would be clobbered by backing
  up", that backup already exists: move it away or use another `--backup=EXT`.
  `system.homeManagerBackupExtension` (`null` turns it off in
  `hosts/<host>/system.nix`) makes every activation, nightly included, back up;
  `--no-backup` overrides it (termuxpp `docs/en/nixpp-cli.md`).
- From an Android failsafe session, `nixpp native-shell` opens the native
  TermuxPP shell; the native controller runs independently of the guest.
- Every new guest program dies with "invalid system call" (SIGSYS): the
  runtime launcher is broken; restore it as in
  [references/launcher.md](references/launcher.md#recover-a-broken-launcher).
- `nixpp gc --keep-generations N` prunes old generations; keep at least the
  previous one until a new generation is verified.
