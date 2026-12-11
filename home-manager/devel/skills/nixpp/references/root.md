# Root in the guest

The guest's `su`, `sudo` and `reboot` (termuxpp
[`nix/home-manager/su.nix`](https://github.com/pschmitt/termuxpp/blob/main/nix/home-manager/su.nix)) hand off to the device's own su on the
Android side through `nixpp enter --outer`. Android binaries do not run inside
the guest, and Magisk refuses requests from it. `sudo CMD` runs guest commands
as root through `<runtime dir>/session.sh -- CMD`, which starts only the
launcher. Do not use `nixpp login` as root: Magisk sets `HOME=/`, so it tries
a first-start setup and fails with "Read-only file system". Files that root
writes in the guest belong to root afterwards, so never `sudo nix`.
