---
name: nixpp
description: Use when enrolling (setting up from scratch) a TermuxPP phone with `nixpp setup`, or upgrading, inspecting, rolling back or debugging the Nix guest system on a TermuxPP phone with `nixpp` (status, generations, upgrade, rebuild, doctor, gc, recover), when deploying a nixos-config or termuxpp change to the phones, or when a phone's guest system is stale or broken after an upgrade.
---

# nixpp

`nixpp` manages the declarative Nix guest system of a TermuxPP phone. The guest
system is `termuxppConfigurations.<host>.system` in nixos-config; its source
and the `nixpp` code live in the termuxpp repository (`pkgs/nixpp`), consumed by
nixos-config through its `termuxpp` flake input. Background and the full command
reference: nixos-config `docs/termuxpp/system.md` and `docs/termuxpp/README.md`.
App builds and the fork itself are the `termuxpp` skill.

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
   - **Uncached ARM Rust builds:** If the guest closure needs to compile an
     `aarch64-linux` Rust package, including a newly pinned dependency such as
     `rworker`, use the `circus-build` skill to find or queue the exact
     revision's guest system build on a native ARM64 worker. Verify the
     assigned builder, then upgrade from the signed cache. An x86 builder can
     advertise `aarch64-linux` through emulation, and Rust builds there have
     repeatedly added tens of minutes to phone deployments.
   - **Without waiting for CI:** `nixpp upgrade --remote-eval` evaluates and
     builds the configured flake on the first reachable configured builder and
     switches; `nixpp upgrade --rworker` does the same on a leased native ARM
     (`gh-aarch64`) runner: nixpp leases it through the rworker controller of
     the `lease` section of `/etc/nixpp/upgrade.json` with the phone's own key
     (no mesh needed), evaluates and builds the latest revision there (the
     nightly job's path) and fails instead of installing an older system.
     Both imply `--build`; the builders route does not guarantee a native ARM
     builder. `--rworker` without a `lease` section uses the `rworker-nix`
     wrapper. Nix caches what
     `github:…/main` resolves to for about an hour (`--rworker` upgrades
     refresh it); pass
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
   - `--rworker` on several phones at once works, one lease each (three in
     parallel on 2026-12-10). Never while the controller host (`lease.controller`)
     is deployed: its switch ends leases (exit status 255, "Broken pipe") and
     refuses new ones ("the runner lease ended"). Check Concord for its
     `deploy:<host>` claim and wait until no `switch-to-configuration` runs.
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
     not contain the words otherwise.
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

A switch that sits on "check" for minutes is the thorough runtime check: an
offline `nixpkgs#lib.version` evaluation, about 4 minutes on slow eMMC (mp4).
It runs in the controller before and after activation and in Home Manager's
acceptance check. `nixpp.lifecycle.thorough = false` in a host's `home.nix`
turns all of them off (the manifest's `thoroughCheck`). The native nixpp only
picks up the setting after it has been updated, i.e. from the next switch on.

The nightly job (`termuxpp-nightly-update`, Wi-Fi and charging only) runs
`nixpp upgrade --rworker`: it builds the latest `main` on a leased `gh-aarch64`
runner through the controller's restricted `phone-rworker` account, retries
within its budget and never installs an older system ("latest or nothing").
`termuxpp-nightly-update --check` shows its readiness, including whether the
controller accepts the phone, without activating anything. Its log is
`~/.local/state/termuxpp-nightly/last-run.log`; a run killed outright (no
`Result:` line) is kept as `killed-run.log`, and `adb shell dumpsys activity
exit-info dev.pschmitt.termux` gives Android's reason (for example
`MemoryLimiter:AnonSwap`, in the phone's local time). Phones are on neither NetBird
nor Tailscale: anything that needs a mesh route to an OpenStack worker fails
there ("does not accept SSH").

### The Android executables build on aarch64

The runtime `nixpp-runtime-termux`, its bootstrap seed, the launcher and
`rbw-termux` are Android/AArch64 executables. nixos-config takes them from
TermuxPP's packages for the aarch64 nixpkgs (nixpkgs' clang and lld against the
NDK sysroot; the NDK's own toolchain only runs on x86_64), so the whole guest
system builds on a native ARM lease or Circus ARM builder with no x86_64
prerequisite (since nixos-config 0ab1e29b, 2026-12-02). A "platform mismatch"
asking for `x86_64-linux` means an x86_64 package crept back into the closure:
find it with the check in nixos-config `docs/termuxpp/system.md` instead of
building it by hand on an x86_64 worker.

### Launcher updates

Generations ship the guest launcher (`native/launcher`), built for the
runtime's syscall stub address (`system.launcherStub`). Read
[references/launcher.md](references/launcher.md) before changing the
launcher, enrolling a host, or when every new guest program dies with
"invalid system call".

### The native prefix

The app's native prefix is the slim outer layer (nixpp, rbw, the seed, the
app's tpp; no Termux packages, bash or APT), kept current by generations,
never by `apt`. Read [references/outer-layer.md](references/outer-layer.md)
before adding a file to `system.nativePrefix`, when a prefix file is not
updated, or to slim an old Termux prefix in place without wiping the guest.

## Build the phone artifacts

Build on rworkers, never on the workstation or a phone, and push every result
with `nix path-info -r PATH | niks3 push --stdin`. The procedures live in the
docs; follow them instead of improvising:

- Guest systems (p11, zf10): nixos-config `docs/termuxpp/system.md`, "Build
  on a native aarch64 rworker" (on a `gh-aarch64` lease).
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
   outer environment". Such APKs and zips embed
   private config: keep them 0600 and local. Reinstalling (`adb install -r`)
   does not re-extract the prefix, so a changed `nixpp` or `setup.conf` needs
   a cleared app (fresh bootstrap) or an env override such as
   `NIXPP_SETUP_CONTROLLER`.
2. Let the first-start bootstrap finish (the session prompt is the seed
   guest, `(nix) nix:~$`; red `path ... is not valid` gcroot lines are noise).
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
   latest `--flake` there (private inputs over `git+ssh`, no tokens; the lease's
   own store, so the S3 cache applies), copies, activates and clones the
   dotfiles. `--published` installs the CI-pinned system instead. Re-running
   resumes.
5. Open a new session (exit the seed session) and check `nixpp status`.

A "platform mismatch" on the lease: see
[The Android executables build on aarch64](#the-android-executables-build-on-aarch64).
Before a setup or upgrade test, build the host's system for the current `main` (nixos-config `docs/termuxpp/system.md`, "Build on a
native aarch64 rworker") and push them: the phone then copies from the signed
cache instead of through the controller relay. Never redeploy the controller
host while a phone copies through its relay: the switch cuts the connection
("Software caused connection abort") and the run fails.

## Recover

- `nixpp rollback` activates the retained previous generation.
- `nixpp recover` restores the generation recorded before an interrupted
  activation.
  A failed activation (for example Home Manager refusing to clobber an
  existing file) needs it before the next switch; then retry with `--backup`.
  If the error says `<file>.EXT` "would be clobbered by backing up", that
  backup already exists: move it away or use another `--backup=EXT`.
  `system.homeManagerBackupExtension` (default `nixpp.bak`; another extension
  or `null` to turn it off in `hosts/<host>/system.nix`) makes every
  activation, nightly included, do this; `--no-backup` overrides it.
- From an Android failsafe session, `nixpp native-shell` opens the native
  TermuxPP shell; the native controller runs independently of the guest.
- Every new guest program dies with "invalid system call" (SIGSYS): the
  runtime launcher is broken; restore it as in
  [references/launcher.md](references/launcher.md#recover-a-broken-launcher).
- `nixpp gc --keep-generations N` prunes old generations; keep at least the
  previous one until a new generation is verified.
