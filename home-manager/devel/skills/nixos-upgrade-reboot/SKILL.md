---
name: nixos-upgrade-reboot
description: Restart NixOS upgrades on the rofl-* and oci-* fleet, reboot each host as soon as its upgrade is complete and a new kernel is pending, and verify the result without waiting for unrelated hosts. Use when the user asks to upgrade, update or reboot the rofl/oci servers, or to restart nixos-upgrade.service across the fleet.
---

# NixOS Upgrade and Reboot

Use this skill for live maintenance of the `rofl-*` and `oci-*` NixOS hosts when
the user asks to restart `nixos-upgrade.service` and reboot hosts that have a
new kernel waiting.

## Scope and inventory

Read the repository `AGENTS.md` first. Take the target set from the `rofl-*`
and `oci-*` entries of the host table in `hosts/default.nix` (the hosts under `hosts/`,
minus `test-delete-*`) and the local SSH configuration; do not assume that a
remembered host list is still current.

Use SSH aliases where available and run independent host checks in parallel.
Use non-interactive SSH with a connection timeout, `BatchMode=yes`, and
`sudo -n`; never wait for a password or guess around an access failure.

Other hosts with remote LUKS unlock (for example a laptop the user names) use
the same procedure. Claim `deploy:<host>` in Concord for every target first
(see `AGENTS.md`), and check `inspect_work` for other agents' deploy claims:
an upgrade another agent started may build an older commit than yours, so
confirm afterwards which revision each host built (`journalctl -u
nixos-upgrade | grep -oE 'github:pschmitt/nixos-config/[0-9a-f]+'`).

## Script

[`scripts/upgrade-reboot.sh`](scripts/upgrade-reboot.sh) `[--no-start]
[--controller HOST] HOST` runs the whole per-host flow below: start (or watch)
the upgrade, read the result and kernel state, wait for a fresh signed initrd
baseline on the unlock controller, reboot, and verify. Run one instance per
host in the background, each writing its own log, so every host reboots as
soon as it is ready:

```sh
for h in rofl-11 rofl-12 oci-01; do
  scripts/upgrade-reboot.sh "$h" > "$scratch/rb-$h.log" 2>&1 &
done; wait
```

`--controller` defaults to the local host; pass the host that runs
`luks-ssh-unlock-<host>.service` when you are elsewhere. The script reads
`SSH_HOSTNAME` and `INITRD_CHECKSUM_DIR` from that controller's
`/etc/luks-ssh-unlock/<host>.env`. Its gate is the stored baseline in
`<INITRD_CHECKSUM_DIR>/<SSH_HOSTNAME>/initrd-checksum/`: a `checksum` newer
than the upgrade, a non-empty `checksum.sig`, and a `meta.json` whose
`generation` is the one the target boots next (`/nix/var/nix/profiles/system`).
The receiver logs no reliable per-target line, so do not gate on the journal.
It leaves the host running and exits non-zero when anything is missing. Read every
`back:` line: it lists failed units, which the script does not fix.

Units that commonly fail only because of boot ordering when several hosts
reboot together (an NFS mount whose server is still rebooting, a unit whose
credentials were not yet in place) can be restarted with `systemctl
reset-failed` plus a restart once the dependency is back; anything else needs
diagnosis.

## Determine reboot state

On each host, capture:

```sh
uname -r
readlink -f /run/booted-system/kernel
readlink -f /run/current-system/kernel
sudo -n systemctl show nixos-upgrade.service \
  -p ActiveState -p SubState -p Result
```

The authoritative pending-reboot check is whether the resolved
`/run/booted-system/kernel` and `/run/current-system/kernel` paths differ. A
`uname -r` difference is useful context, but do not replace the generation-path
comparison with package-name guesswork.

When you capture several values in one SSH call, print one value per line and
read them line by line. A single space-separated `echo` shifts every later
field when one value is empty: `ExecMainExitTimestamp` is empty on some hosts,
and that once turned a pending kernel into "no reboot needed". Use
`InactiveEnterTimestamp` for the upgrade's completion time.

## Start upgrades

For each target whose `nixos-upgrade.service` is not already active, run:

```sh
sudo -n systemctl restart nixos-upgrade.service
```

This is a oneshot upgrade and may take many minutes while it evaluates,
downloads, or builds a complete NixOS system. If the unit is already active,
treat that as an upgrade in progress and monitor it; do not interrupt it with a
second restart unless the user explicitly asks for that.

Track each host independently. A completed unit normally reports
`ActiveState=inactive`, `SubState=dead`, and `Result=success`; use the unit's
journal to confirm completion. A client SSH command can lose its D-Bus
connection during activation or service restarts. Do not call that a failed
upgrade until an independent SSH check confirms a failed unit or error journal.

## Reboot completed hosts promptly

As soon as one host's upgrade is complete, re-check its booted/current kernel
paths. If they differ, reboot that host immediately:

```sh
sudo -n systemctl reboot
```

Do not wait for other hosts' builds to finish. Never reboot a host while its
upgrade unit is still active. Hosts with no generation mismatch do not need a
reboot.

### Verify remote unlock readiness

Do not use an elapsed-time delay as the reboot gate. The target's signed initrd
checksum must be current on the configured `luks-ssh-unlock` controller before
rebooting; a recent timestamp alone is not sufficient if collection or
validation is failing.

After a successful upgrade with a kernel-generation mismatch:

1. Derive the controller and instance for the target from the active NixOS
   configuration. Start with the public repository's
   `services/luks-ssh-unlock/fleet.nix` and host imports, then follow the
   `nixos-config-private` input for private modules or host-specific overrides.
   Use the controller's deployed configuration (its
   `luks-ssh-unlock-<target>.service` unit: `systemctl cat` it over SSH) to
   identify the target instance; if you need the evaluated
   `services.luks-ssh-unlock.instances` value, evaluate on an `rworker`,
   never locally. Do not assume a controller, hostname, or target list from
   memory.
2. Inspect that instance's journal from the upgrade completion time onward.
   Check for checksum fetch failures or SSH/healthcheck errors. Successful
   healthchecks may be intentionally silent, and a controller-side health check
   before the upgrade does not prove the new checksum was collected.
3. Read the instance's configured `initrdCheck.dir` (the `INITRD_CHECKSUM_DIR`
   value) from that deployed unit's environment. Confirm the checksum and detached
   signature exist in its per-target directory, and that the successful
   collection is newer than activation. Verify the signature with the target's
   trusted SSH host key as configured by Nix. Treat timestamps as supporting
   evidence alongside a successful fetch and signature verification. Resolve
   private module values from the private checkout or the deployed unit
   rather than copying sensitive data into notes.
4. If the new checksum has not been collected, or the controller reports a
   missing file, signature/checksum validation failure, or skipped unlock,
   leave the host running and diagnose the controller/target exchange. Do not
   bypass signature validation or reboot on a timer. Recheck after the
   controller records a successful post-activation collection.
5. Re-check that the upgrade unit is inactive and the kernel paths still
   differ, then reboot that host promptly without waiting for unrelated builds.

After reboot, the target may briefly present its distinct initrd SSH host key.
Use the trusted initrd host-key record to validate it; never overwrite
`known_hosts` or disable checking blindly. If validation succeeds, a temporary
`UserKnownHostsFile=/dev/null` plus `StrictHostKeyChecking=no` may be used only
for the narrowly scoped post-reboot check. Report the key change and do not
silently alter persistent SSH configuration.

After reboot, retry SSH for a bounded period and verify:

- the host is reachable and has the expected hostname;
- `uname -r` reflects the new kernel;
- `/run/booted-system/kernel` and `/run/current-system/kernel` now match; and
- `nixos-upgrade.service` is inactive/dead/success.

## Completion and reporting

It is acceptable to finish once all currently completed hosts have been
processed, even if another host is still building. Leave unfinished upgrade
services running and report them as pending rather than stopping or restarting
them again.

Report per host:

- upgrade action and final systemd result;
- old/new running and current kernel generations;
- whether a reboot was performed and post-reboot verification; and
- any access failures, key changes, or rebuilds still in progress.

Do not claim a reboot or upgrade is verified solely because the command was
accepted; confirm the post-action state where connectivity permits.
