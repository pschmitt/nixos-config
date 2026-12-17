{ lib, ... }:
{
  imports = [
    ./disk-config-data.nix
  ];

  # Data volume: holds /home (see disk-config-data.nix)
  boot.initrd.luks.devices.data-encrypted = {
    # device = "/dev/sdb";
    keyFile = lib.mkForce "/sysroot/etc/crypttab.d/keyfiles/data";
  };
}
