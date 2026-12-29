# TECHO5 on the Lenovo Smart Clock

[TECHO5](https://github.com/HuskerMinion/techo5) releases carry no image for
the Lenovo Smart Clock (board `sparrow`). We build one with Nix and offer it to
the clock from a server at home, so Home Assistant shows new versions on the
clock's firmware update entity.

| Part | Where |
| --- | --- |
| Image: daemon, Bluetooth modules, root filesystem | [`pkgs/techo5-sparrow`](../pkgs/techo5-sparrow) |
| Server and manifest signing | [`modules/techo5-updates.nix`](../modules/techo5-updates.nix) |
| Host, address and keys | private configuration |

## How an update gets to the clock

1. The daily package update moves `pins.json` to the latest release. It checks
   the release's signed manifest first.
2. Once that is merged, the server's next upgrade builds and signs the image.
3. The clock asks the server a few times a day. Home Assistant then offers the
   update, or the clock installs it by itself if *Install updates
   automatically* is on.
4. The clock writes the image to its spare slot and restarts. If the new
   version does not run for five minutes within three starts, it goes back to
   the old one.

To move to a release right away: `just nix-update techo5-sparrow`.

## First install

The server's address and public key are built into the image, so a clock on an
upstream build needs the image once by hand:

```sh
image=$(nix build --no-link --print-out-paths '.#nixosConfigurations.HOST.config.services.techo5-updates.package')
scp -O "$image"/rootfs-*.tar.gz CLOCK:/data/techo5-linux/rootfs.tar.gz
ssh CLOCK 'PATH=/usr/local/sbin:$PATH; slotctl install /data/techo5-linux/rootfs.tar.gz && reboot'
```

The same applies after changing the address or the key.

## When a build fails

- **`busybox-extras` cannot be downloaded:** Alpine only keeps the latest build
  of a package. Take the current version in `default.nix`.
- **`git stand-in: not the pinned source`:** upstream moved to another kernel
  source. Copy the commits from `tools/linux/sparrow/build-bt-modules.sh` into
  `bt-modules.nix`.
- **`substituteInPlace` cannot find the kernel's build date:** upstream changed
  how it picks the Bluetooth modules. It does not know our clock's kernel (built
  18 November 2020), so `default.nix` adds it to the 2020 set. Without that,
  Bluetooth stays off, and nothing in Home Assistant says so.
