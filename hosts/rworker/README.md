# rworker

A disposable, encrypted build VM on OpenStack. The nixbot host creates them
from one image for two uses: as Nix remote builders for nixbot (autoscaled by
build demand) and as ad-hoc workers that agents create for heavy compiles
(the `rworker` skill). Workers hold no secrets and keep nothing across reboots,
except the read-only S3 cache key `rworker` pushes unless told not to
(`--no-nix-cache`, see below).

## Boot

- The image (`images.rworker` in nixbot's jobs) is a GPT disk with only
  an ESP: systemd-boot, the kernel, and the netboot initrd that carries the
  whole system as squashfs. That is the only unencrypted part of the disk.
- In the initrd, `rworker-luks-key` writes a random 64-byte key to
  `/run`. `systemd-repart` then deletes the previous boot's data partition
  (factory reset), creates a new LUKS2 partition with that key and formats it.
  `rworker-open-data` opens it after repart. The key is removed from
  `/run` once the system is up; it never touches a disk.
- The encrypted partition is the writable layer of `/nix/store` and holds
  the build directory. A reboot makes it unreadable; the next boot replaces it.

## Disk layout

One OpenStack volume per worker (250 GiB for the pool, 150 GiB by default
for ad-hoc workers), booted with `hw_firmware_type=uefi`, `q35` and
`virtio` disks:

```
vda                      volume (deleted with the server)
├─vda1   2 GiB   vfat    ESP, the only unencrypted part, from the image:
│                          EFI/BOOT/BOOTX64.EFI            systemd-boot
│                          EFI/rworker/kernel
│                          EFI/rworker/initrd        incl. the system
│                                                          as squashfs
│                          loader/entries/rworker.conf
└─vda2   rest    LUKS2   created by systemd-repart on every boot,
                         random 64-byte key in RAM only
  └─workerdata   ext4    /nix/.rw-store
                           store/  upper layer of /nix/store
                           work/   overlayfs work directory
                           builds/ Nix build directory (build-dir)
                           home/   bind-mounted to /home
                           tmp/    bind-mounted to /tmp
                           var-tmp/ bind-mounted to /var/tmp
```

| Mount | What | Where it lives |
| --- | --- | --- |
| `/` | tmpfs | RAM |
| `/nix/.ro-store` | squashfs of the system closure (from the initrd) | RAM |
| `/nix/.rw-store` | `workerdata` (ext4 inside LUKS2) | `vda2` |
| `/nix/store` | overlay of `.ro-store` and `.rw-store/store` | RAM + `vda2` |
| `/home` | bind mount of `/nix/.rw-store/home` | `vda2` |
| `/tmp`, `/var/tmp` | bind mounts of `/nix/.rw-store/tmp`, `var-tmp` | `vda2` |

Only `/` itself (16 GiB, half the RAM) is a tmpfs: work trees, caches
(`~/.cargo`, Gradle) and temporary files of compilers and linkers all land
on the volume.

Every boot runs, in the initrd: `rworker-luks-key` (key to
`/run/rworker/luks.key`), `systemd-repart --factory-reset=yes`
(drops the old `worker-data` partition, creates and encrypts a new one,
formats it), `rworker-open-data` (`systemd-cryptsetup attach` after
repart; not a crypttab entry, which would bind to the old partition's
device) and the mounts above. Once the system is up,
`rworker-forget-luks-key` removes the key file; the volume key stays
only in the kernel's device-mapper table. Check it on a worker with
`lsblk -o NAME,TYPE,SIZE,FSTYPE,MOUNTPOINTS` and `findmnt /nix/.rw-store`.

## Joining nixbot

- rworker's `nixosModules.workerControl` does the joining (see rworker's
  `docs/images.md`): `rworker-bootstrap` takes the instance name (as
  hostname) and the creator's SSH keys from the OpenStack metadata service,
  and `rworker-netbird-up` and `rworker-tailscale-up` join NetBird and
  Tailscale with the one-off keys from the user-data
  (`netbird_setup_key`, `tailscale_auth_key`, tagged `tag:rworker`). The
  two joins are independent: when one overlay or its coordination service
  is down, the other still gets the worker reachable. A missing key or a
  failed join is only logged and does not stop the Circus agent either.
  The control host and the client pick whichever overlay answers on SSH
  (NetBird first).
- SSH listens on the NetBird and Tailscale interfaces only. Three accounts can log in, all
  with keys only (there are no passwords), and nobody on the console. The
  main user's keys (`mainUser.authorizedKeys`) work for all three:
  - the main user (with passwordless sudo), for debugging;
  - `nix-remote-builder` (nixbot's pool, plus the shared builder key);
  - `rworker` (the login of every rworker worker, from rworker's
    `nixosModules.workerImage`; `agent` before): additionally the creator's keys from
    `agent_authorized_keys` in the user-data, written to
    `/run/ssh-authorized-keys/rworker`. Its home is on the encrypted partition;
    it is a trusted Nix user so it can serve as a remote builder, and has
    passwordless sudo too, for debugging inside a job (gdb, `/proc`).
- Users of ad-hoc workers: see the `rworker` skill.
- The SSH host key is printed to the serial console as
  `RWORKER-HOSTKEY <type> <key>` (`NIXBOT-WORKER-HOSTKEY` before rworker
  renamed it), so the autoscaler can read it through
  the OpenStack API instead of trusting it on first use.

## Metadata on the worker

`/run/rworker/metadata.json` (world-readable) holds what the worker knew at
boot: its name, UUID and availability zone, the boot time, its NixOS system
path, and the server metadata from its creation (`rworker-kind`, formerly `nixbot-worker`,
`owner`, `created_at`, `expires_at`, `max_lifetime` and the creator:
`agent`, `agent_id`, `agent_pid`, `agent_session`, `topic`, `cwd`; ad-hoc workers only
for the latter ones). It is written once (`"source": "initial"`); a later
`rworker extend` only changes OpenStack.

`rworker-metadata` pretty-prints it, with the current server metadata from
the metadata service (expiry, `last_active` set by the reaper) and the
machine's CPUs, memory, free disk, load and overlay IPs (NetBird, Tailscale); `--json` prints
JSON, `--initial` skips the metadata service.

## Test

`checks.x86_64-linux.rworker-boot` boots the image twice in QEMU (UEFI)
and checks from the outside that each boot creates a new LUKS2 volume and a
new host key.

## Private S3 cache

Ad-hoc workers can substitute from the private S3 Nix cache. The image
only provides the hooks, so a worker nobody pushed to holds nothing:

- `/run/rworker-nix` (tmpfs, `rworker`, 0700) is created at boot (tmpfiles).
- `/var/lib/rworker/jobs` (`RWORKER_JOBS_DIR`, `rworker:rworker`, setgid 2770)
  holds the jobs, on the encrypted partition like `/home`; the main user is in
  the `rworker` group and reads and writes them too.
- `nix.conf` ends with `!include /run/rworker-nix/nix.conf`, ignored while the
  file does not exist.
- `nix-daemon` runs with `AWS_SHARED_CREDENTIALS_FILE` pointing at
  `/run/rworker-nix/aws-credentials`, because the daemon does the substituting.
- `rworker-nix-config.path` watches `nix.conf` and runs
  `rworker-nix-config.service`, which restarts `nix-daemon` (it reads its
  configuration only at start, and the client does not use sudo).

`rworker nix-cache NAME` runs on the client, and `up`/`exec` do the same by
default when the client has an `s3://` substituter (`--no-nix-cache` skips
it): it
pushes the client's `s3://` substituters, the trusted public keys and the one
AWS profile those URLs name over SSH, credentials first and `nix.conf` last
(replacing `nix.conf` triggers the restart). The secret travels on stdin
only: not through the OpenStack user-data (the metadata service stays
readable on the worker), not through the control host, and never in argv.
The client then checks that the worker reaches the bucket and that the daemon
restarted.

The key must be read-only: the `rworker` user can read it. The cache's
read-only identity is a separate project whose S3 tenant only the bucket
policy lets read (see the private repository's niks3 notes). Nothing on a
worker needs write access: nixbot pushes finished builds through the niks3
API.

Pushing from a worker is the exception that goes through the API, with the
worker's own token: unless `--no-niks3-token` was given (or the profile opts
out), `rworker up` has the control host sign a short-lived niks3 token that
expires with the worker and install it in `/run/rworker-niks3` (tmpfs,
written by `nix-remote-builder`, readable by `rworker`). Every `extend`
replaces it with one for the new lifetime. The `niks3` command on the worker
picks the token and server URL up from there, so `niks3 push PATH` just
works. The token only lets the worker write `rworker-*` pins. Workers from
an older image lack the directory and are skipped.


## Cross-architecture builds

The image registers `aarch64-linux` through qemu-user (`boot.binfmt`
in `builder.nix`), so a worker can build derivations for the aarch64 hosts
(for example `nixosConfigurations.oci-01`). Emulation is several times slower
than a native build; use it for closures that no cache holds. Workers created
from an older image lack the registration and fail with `platform mismatch`.
