---
name: deploy
description: Use when asked to "deploy" something to the hosts - a project of ours (rbw, browser-daemon, bruvtab, monarch, teams-live, stricknani, ...) or a nixos-config / nixos-config-private change. Deploying means bumping the flake input in nixos-config, pushing and restarting nixos-upgrade on the relevant hosts. It does not mean cutting a version, tagging or publishing (that is the `release` skill).
---

# Deploy

"Deploy X" means: get the current state of X onto the hosts that use it. In practice:

1. bump X's input in the `nixos-config` flake lock,
2. commit and push,
3. restart `nixos-upgrade.service` on the relevant hosts,
4. verify the switch.

It does **not** mean tagging, versioning or publishing X. If the user wants a new version cut,
use the `release` skill and continue here afterwards. When "deploy" is ambiguous, this reading is
the default; do not start a release.

The user usually deploys **as soon as possible, to check on things live**. So be fast: no release,
no tag, no waiting for CI, no extra pre-flight checks beyond the ones below. Start with the host
the user will look at, and run the other hosts in parallel rather than one after another. Then
say where and what to look at (host, unit, version) as soon as it is live. Only slow down for a
real risk: a failed verification, an unexpected reboot, or someone else's live claim.

`AGENTS.md` of `nixos-config` has the rules (no local evaluation, Concord claims, deployment
gotchas). This skill is the order of steps.

## Steps

1. **Source is pushed.** Inputs such as `github:pschmitt/rbw` track the default branch, so the
   lock can only pick up pushed commits. Check `git status` and `git log @{u}..` in the project.
   No tag is needed for a deploy. Say so if the project has unpushed or uncommitted work you are
   not deploying.
2. **Bump the lock locally**: `nix flake lock --update-input <name>` in `nixos-config`. No
   `rworker` needed; a lock update puts no real load on the machine. (Builds and full
   evaluations still go to a worker.) For a change in
   `nixos-config-private`, push the private repo first, then bump `nixos-config-private`.
   browser-daemon has its own `rbw` input (pin it after an rbw deploy per rbw's `AGENTS.md`), and
   daemon/container changes also require updating its Home Assistant app once `docker.yaml` finishes.
   luks-ssh-unlock embeds `console-core`: after a console deploy, run luks-ssh-unlock's
   `scripts/bump-console-core.sh` and push, then `nix flake update console luks-ssh-unlock` in one
   commit (console's `AGENTS.md`, "Deploy").
3. **Check the lock diff** before copying `flake.lock` back: only the intended input changed, and
   nobody edited the local lock meanwhile (`nix` skill). Pass `--override-input` for uncommitted
   private changes only when you really are testing, never for a deploy.
4. **Commit and push to `main`.** Message: `bump my privates` for the private input, otherwise a
   short description of what the bump brings ("Update teams-live push registration"). Leave
   unrelated modified files out: commit by path (`git-commit` skill).
5. **Pick the hosts.** Those that use the changed thing, by role (private `brkn-infra` skill).
   Skip images and throwaway hosts (`iso*`, `test-delete-*`). Decide from roles and what the
   input provides; do not evaluate to find out unless you are truly unsure, because it is slow
   (then compare `config.system.build.toplevel.drvPath` per host before and after the bump on the
   worker and deploy to the hosts whose derivation changed).
6. **Claim, then deploy, host by host.** Concord `start_work` with `modules: ["deploy:<host>"]`
   (look at `inspect_work` first). When the session started in the project's repository, the
   claim must still go to the `nixos-config` workspace: pass `workspace_id: "github.com/pschmitt/nixos-config"`
   to `start_work`, `inspect_work` and `finish_work` every time (a `cwd` alone does not
   select it). Without it, the claim lands in the project's workspace, and a later
   `finish_work` with the same task id can close the wrong task. Give the deploy claim a task id
   of its own, not the project task's. A claim whose holder is `agent-away` for hours is dead:
   check the host is idle (`systemctl show -P ActiveState nixos-upgrade` is not `activating`,
   nothing mid-reboot; `is-active` fails during a run, see step 7), then
   clear it with `concord -C <repo> release <task> --close -r "<why>"` and go on. Then restart
   the unit:
   - on the current host: run locally, `sudo -n systemctl restart nixos-upgrade.service`
     (never SSH to yourself; without `sudo -n` it fails with "interactive authentication");
   - on another host: `ssh <host> sudo -n systemctl restart --no-block nixos-upgrade.service`
     (a non-root login needs `sudo -n` there too, and `--no-block` keeps the SSH call from
     waiting for the whole upgrade).

   `nixos-upgrade` resolves `github:pschmitt/nixos-config` through Nix's fetcher cache, which
   keeps a branch's commit for up to an hour (`tarball-ttl`). An upgrade started within that hour
   of an earlier one can build the `main` it saw before your push and report success without
   your bump (2026-12-16, fnuc/gk4/ge2: a second adbhub bump 15 minutes after the first was
   missing). When the host upgraded less than an hour ago, refresh the cache first, as the user
   that runs the upgrade (root): `sudo -n nix flake metadata --refresh github:pschmitt/nixos-config`
   locally, `ssh root@<host> 'nix flake metadata --refresh github:pschmitt/nixos-config'`
   elsewhere; its `Revision` must be your pushed commit. Then restart the unit.

   Deploy from the pushed commit. To try something live before committing, use
   `just deploy <host>` from another host (`AGENTS.md`); commit and push once it works.
   Read the overlaps `start_work` returns before restarting anything: most name `flake.lock` and are
   noise, but one that names another active task with `deploy:<host>` (it shows as `shared
   module(s): <host parts>, deploy`) means someone else holds the host. Then do not deploy: tell that
   agent your bump is on `main`, or wait until it releases the host (2026-11-30, rofl-15: a deploy
   started over another agent's claim and had to be stopped).
7. **Wait, then verify.** `nixos-upgrade` is a oneshot unit: it stays `activating` for the whole
   upgrade, and `systemctl is-active` already fails then, so a `until ! systemctl is-active ...`
   or `while systemctl is-active -q ...` loop returns at once. Wait in the background with
   `while [ "$(systemctl show -P ActiveState nixos-upgrade)" = activating ]; do sleep 10; done`.
   Until the run ends, `Result` and `ExecMainStatus` still describe the *previous* run, so
   `Result=success` alone proves nothing; an empty `ExecMainExitTimestamp` means it is still
   running (2026-12-15, fnuc: a deploy was reported done while the build was still going).
   Then verify each host: `readlink -f /run/current-system` changed, the unit is `inactive` with
   `Finished NixOS Upgrade` in `journalctl -u nixos-upgrade`, and the thing you deployed is there
   (version, unit, file). Find the deployed binary through the unit, not the process:
   `systemctl show -P ExecStart UNIT` names its store path. `/proc/PID/exe` of a service that
   runs as its own user is unreadable without root, so `readlink` returns nothing and a `grep`
   on it reports 0 matches, which looks like the old version (2026-11-25, browser-daemon). Grep
   for a string the program prints (a log message), never for a code comment: comments are not
   in the binary. Many packages are `wrapProgram` wrappers: `bin/NAME` is then a short bash
   script with no strings of the program, and the program itself is `bin/.NAME-wrapped`; grep
   that one (2026-11-29, luks-ssh-unlock). A reboot is pending only when `/run/booted-system/kernel` or
   `/run/booted-system/systemd` differs from `/run/current-system`; then tell the user
   instead of rebooting. The journal's "Reboot is advised" also shows when only the
   initrd was rebuilt, which needs no reboot (2026-12-01, rofl-13/14/16). A `just deploy` SSH timeout is not a failure until you checked
   (`AGENTS.md`, deployment gotchas). Release the Concord claim as soon as the switch is verified,
   and also when the switch fails or never starts and another agent should take the host: close the
   deploy task with `finish_work` outcome `complete` (or `closed`), never `handoff`. A handoff keeps
   the task active and the `deploy:<host>` claim held, so the next agent stays blocked until it asks
   (2026-11-30, rofl-15).
8. **Report** what was bumped (old and new commit), which hosts, which were skipped or off.

## One command for steps 2 to 7

For a project input deployed again and again (a dashboard tweak, then the next), take the Concord
claim (step 6) and run [`scripts/deploy-input.sh`](scripts/deploy-input.sh) as a background
command:

```bash
scripts/deploy-input.sh -m "$(printf 'Update circus-extras: <what it brings>\n\n<attribution lines>')" \
  --unit circus-extras --grep '<a string the new version contains>' circus-extras rofl-15
```

It refuses to touch a `flake.lock` someone else has modified, bumps only that input, commits
(signed) and pushes, restarts the upgrade on each host (locally for the host you are on), waits
for the oneshot to leave `activating`, checks `Finished NixOS Upgrade` and the new
`/run/current-system`, and with `--unit`/`--grep` greps the unit's package for the new string
(through `ExecStart`, so wrappers and service users do not fool it; `--user` for a user service
such as maoline on fnuc). It mentions a pending reboot instead of rebooting. Hosts run one after another, which respects the build-node rule
below; deploy unrelated client hosts in parallel with separate runs. Exit 3 means a host is still
upgrading after `--timeout`: see the next section. It does not stop a stalled upgrade for you.

## Small hosts that build locally

Some hosts are too small to build their own upgrade: small cloud VMs (for example aarch64 with
1 vCPU and a few GB of RAM) with no remote builders (`nix config show | grep -E '^(builders|max-jobs) '`
shows an empty `builders`). When the bump brings an uncached derivation (a fresh project commit with
Rust or npm builds), `nixos-upgrade` there compiles it on one core for half an hour or more, or
gets killed. Check before restarting, not after (2026-12-09, Monarch: one such upgrade was stopped
after 15 minutes of downloading toolchains).

For those hosts, build the system first on a native runner of the host's architecture and push it:

```bash
w=$(rworker up --profile gh-aarch64 --ttl 2h --topic "<host> system closure" --agent-id "$ID" --json | jq -r .name)
rworker start "$w" --topic "build <host> toplevel" -- 'nix build --accept-flake-config -L --max-jobs auto -o ~/sys "github:pschmitt/nixos-config/<full commit sha>#nixosConfigurations.<host>.config.system.build.toplevel" && nix path-info -r ~/sys | niks3 push --stdin > ~/push.jsonl; echo PUSH_RC=$?'
rworker wait "$w" JOB        # in the background
rworker down "$w"            # after PUSH_RC=0
```

Then restart `nixos-upgrade` on the host: it only substitutes and switches (about a minute). Use the
**full** commit SHA of the pushed `nixos-config` commit; a GitHub flake ref with a wrong or short
hash fails with HTTP 422. `gh-x86_64` is the counterpart for small x86-64 hosts. Do not use
`scripts/deploy-input.sh` for these hosts: it restarts the upgrade right after the push. Bump,
commit and push by hand (steps 2 to 4), build as above, then restart. See the `rworker` skill for
`gh-aarch64` leases.

The full `toplevel` of the OCI hosts (oci-*) does not build on GitHub runners: the
`oracle-cloud-agent` RPM fetch from `yum.eu-frankfurt-1.oci.oraclecloud.com` fails there, so the
build stops at `etc` and `nixos-system-*` (2026-12-16, oci-03). That RPM is fixed-output and
already in the host's store, so build only what the bump changed: take the `.drv` paths of the
project's package and its unit from the failed `build.log` (for monarch `monarch-<version>.drv`
and `unit-monarch.service.drv`), then on the worker
`nix build --accept-flake-config --keep-going --no-link --print-out-paths <pkg.drv>^out <unit.drv>^out > ~/out`
and `nix path-info -r $(cat ~/out) | niks3 push --stdin`. The host builds the few small
remaining derivations itself in about a minute. Run commands on a lease with
`rworker ssh <name> -- '<cmd>'`; `rworker exec` creates a new ad-hoc VM instead.

## Slow or hung build nodes

`nixos-upgrade` offloads to the shared build nodes (rofl-13 to rofl-16). When they are busy
(load around 20, for example while CI runs on them), an upgrade stays `activating` for half an
hour with the journal stuck at `building ... on 'ssh-ng://...'` or `copying path ... to
'ssh-ng://...'`, and the unit's cgroup only holds idle `nix` and `ssh` processes. Restarting
the unit hangs the same way (2026-11-20, fnuc and gk4). Do not wait it out:

1. Stop the upgrades (`systemctl stop nixos-upgrade`, safe before the switch).
2. Build the hosts' `system.build.toplevel` for the pushed commit on an `rworker` and push the
   closures to S3 (`rworker` skill, [host-closures](../rworker/references/host-closures.md)).
   Build with the pinned inputs, authenticated through `nix-auth.conf`
   ([secrets-private-inputs](../rworker/references/secrets-private-inputs.md)); an
   `--override-input` of the private input changes the closure, and the targets then miss the
   cache.
3. Switch each target without remote builders, so it substitutes from S3 instead of queueing on
   the busy nodes. Run it as a transient unit so an SSH drop does not kill it:
   `sudo -n systemd-run --unit=deploy-switch --collect --property=Type=exec bash -lc
   'nixos-rebuild switch --accept-flake-config --fallback --refresh --flake
   github:pschmitt/nixos-config/<commit> --option builders ""'`, then follow
   `journalctl -u deploy-switch`. Hosts that never build themselves (`max-jobs = 0`, e.g. fnuc)
   fail with `local builds are disabled`; when only small derivations are left (config files,
   `home-manager-path`, `etc`), add `--option max-jobs 2`, otherwise build them on the worker
   first.

### Silent hang on a store lock

A different hang: the journal stops after local `building '...drv'...` lines (no `ssh-ng`), the
upgrade's `nix` uses no CPU and has no child processes, and a restart stops at the same spot.
Then another process holds the lock of a store path the upgrade needs. List the holders of
`/nix/store/*.lock` files: for each `WRITE` line of `sudo cat /proc/locks`, match its inode
with `sudo stat -L -c %i /proc/<pid>/fd/*` of that pid. On 2026-12-02 (rofl-15) it was a root
`nix-daemon <pid>` worker serving a ten-hour-old `circus-agent` `nix-daemon --stdio` session,
idle on its socket, locking a path that was never created. Killing that worker (`kill -9`; it
ignored SIGTERM) and its session let the upgrade go on within seconds. On the Circus agent hosts,
`circus-store-lock-reaper.timer` now ends such sessions after 15 idle minutes; a hang there that
lasts longer means the holder is something else.

## CI

Waiting for CI is optional at this stage. The deploy is the check: do not hold it back for the
`nixos-config` push, and load `ci-watch` only if the user asks or the change is large. (The
project's own CI is a `release` concern.)

## Traps

- `nixos-upgrade` deploys everything on `main`, not only your bump. A host far behind builds a lot
  and may pick up other agents' pending changes; look at `git log` since its generation if that
  matters.
- Do not run builds or full evaluations on the machine you are on. A lock update is fine.
- A host that serves builds to others must not restart mid-rollout: its upgrade can freeze the other
  hosts' upgrades in a copy. If they stall, restart their upgrades once it is back.
- **Build nodes first, one of them alone.** When the bump needs a build that is in no cache yet (a
  fresh project commit), never restart the build nodes (rofl-13 to rofl-16) together with each
  other or with their clients: each offloads the same derivation to another, and they wait on
  each other's locks for hours with no error (2026-11-12, browser-daemon). Upgrade one build node
  alone; once it has finished, run the others in parallel. Its finishing does not always make
  the build available to the others: on 2026-11-25 rofl-15 and rofl-16, started 25 s after
  rofl-13 had switched, still built the same browser-daemon derivation on each other and hung for
  30 minutes. Before starting the rest, check that the new store path is in the cache they
  substitute from (`nix path-info --store <cache-url> PATH`); if it is not, start them one at a
  time.
  If upgrades already hang on `building ... on 'ssh-ng://...'`, stop them all
  (`systemctl stop nixos-upgrade`, safe before the switch) and restart in that order.
- A deploy that touches an agent skill or `CONTEXT.md` only takes effect in new sessions.
- **Never pipe a deploy, a build or `nix flake check` into `tail` or `head`.** The pipeline's exit
  status is `tail`'s, so a failed build reads as success; on 2026-12-04 a failed rofl-10 build
  went unnoticed that way. Redirect to a log file and check the command's own status
  (`cmd >log 2>&1; echo $?`, then `tail log`), or use `set -o pipefail`.
- **Changes that depend on each other go out in one bump.** When a project change needs a matching
  `nixos-config-private` change (or the reverse), push both first and update both inputs in the
  same `nixos-config` commit. Bumped alone, either half breaks the hosts: on 2026-12-04, rworker's
  systemd hardening needed `hardening.readWritePaths` for the circus autoscalers' state
  directories in the private config.
- **Files that used to come from yadm.** After a config moved from yadm to Home Manager,
  `home-manager-<user>.service` can fail on the first switch: a yadm alternate symlink
  (`foo##distro.nixos`) "would be clobbered", and identical old copies are "skipped since they
  are the same", so Home Manager never links them. Compare each skipped file with the new
  `home-manager-files` (`cmp`), delete the identical ones, move alternates aside, then
  `sudo -n systemctl restart home-manager-<user>`. See the `nix` skill's
  [yadm-to-home-manager](../nix/references/yadm-to-home-manager.md).
