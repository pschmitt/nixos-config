# Deployment

All entrypoints go through [`yup`](../scripts/yup.sh), which builds with
[nh](https://github.com/nix-community/nh) and shows a package diff:

| Command | What it does |
| --- | --- |
| `yup` | Switch this machine: check out `main`, pull, build the checkout |
| `yup -d` | Switch this machine to the working tree as it is (no switch or pull) |
| `yup -u` | Like `yup`, but update the flake inputs first (the lock file is not committed) |
| `yup HOST...` | Restart `nixos-upgrade.service` on each host (pushed `main`), in parallel |
| `yup -d HOST...` | Copy the working tree to each host and build it there |
| `yup -d --no-private` | Same, but ignore local changes in the private checkout |
| `yup -L` | Print full build logs (nh runs only, not `nixos-upgrade.service`) |
| `yup --reboot` / `--poweroff` | Reboot afterwards on success; power off afterwards even on failure |

With `-d`, uncommitted changes in the private checkout (`PRIVATE_CONFIG_DIR`
or `nixos-config-private.git` next to this repository), or commits ahead of
the revision pinned in `flake.lock`, are copied along and used through
`--override-input nixos-config-private`.

`yupngo` is `yup --poweroff`; set `YUP_POWEROFF_COMMAND` to replace the local power off.
Outside tmux it runs in a new `yupngo-<pid>` tmux session, so a dropped SSH connection does not
stop it (`tmux attach` to get back). On desktops, the `yup-startup` user service runs
`yup` once a day in a pane of the `main` tmux session.

## Deploy a working tree

```sh
just deploy HOST
```

This is `yup --dirty HOST`: it copies the working tree to the target, builds
there and runs `nh os switch`. It includes uncommitted changes, so use it to test them.
Home Manager is part of the host configuration and activates with it.

Without a target, `just deploy` builds and switches on the local machine.

To skip evaluation on the target, pass a closure you built elsewhere:

```sh
just deploy HOST --store-path /nix/store/HASH-nixos-system-HOST
```

## Deploy a pushed commit

Servers and workstations run `system.autoUpgrade` from
`github:pschmitt/nixos-config` every night. To start it now, run this on the
host:

```sh
sudo systemctl restart nixos-upgrade.service
```

or `yup HOST` from another machine, which follows the unit's log.

The upgrade never reboots a host by itself.

## False failures

`just deploy` can report a failure after a successful switch. When
NetworkManager restarts during activation, the SSH session dies with
`Timeout, server HOST not responding`, while `nixos-rebuild` continues on the
target. Check the result on the host:

```sh
readlink -f /run/current-system
nix-env -p /nix/var/nix/profiles/system --list-generations | tail -3
```

Hosts with [`services/initrd-luks-ssh-unlock.nix`](../services/initrd-luks-ssh-unlock.nix)
present a different SSH host key while the initrd waits for the LUKS unlock. A
changed host key warning in that window is expected.
