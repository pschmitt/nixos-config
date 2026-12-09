# Layout of the USB JBOD (ICY BOX enclosure, 4x 8TB):
#
#   4 disks (GPT, one partition each) -> mdadm RAID5 -> LUKS -> LVM VG "data"
#   -> one btrfs per logical volume, mounted below /mnt/jbod/.
#
# This file only *describes* the existing, populated array so that disko can
# derive the fileSystems. NEVER run disko's format/destroy/disko scripts for
# it: that would wipe the data. The LUKS unlock and the on-demand mount
# behaviour live in ./jbod.nix.
{ lib, ... }:
let
  mountBase = "/mnt/jbod";

  # The enclosure is powered on demand: mount lazily, never block boot,
  # unlock the LUKS container as a dependency of the mount.
  mountOptions = [
    "noatime"
    "noauto"
    "nofail"
    "x-systemd.automount"
    "x-systemd.idle-timeout=15min"
    "x-systemd.device-timeout=60s"
    "x-systemd.requires=systemd-cryptsetup@jbod.service"
  ];

  mkDisk = id: {
    type = "disk";
    device = "/dev/disk/by-id/${id}";
    content = {
      type = "gpt";
      partitions.data = {
        size = "100%";
        content = {
          type = "mdraid";
          name = "jbod";
        };
      };
    };
  };

  mkLv = size: name: {
    inherit size;
    content = {
      type = "filesystem";
      format = "btrfs";
      mountpoint = "${mountBase}/${name}";
      inherit mountOptions;
    };
  };

  lvs = {
    backups = "4T";
    blobs = "200G";
    config = "100G";
    documents = "100G";
    downloads = "500G";
    pictures = "100G";
    tmp = "100G";
    videos = "2T";
  };
in
{
  disko.devices = {
    disk = {
      jbod1 = mkDisk "usb-WDC_WD80_EMAZ-00WJTA0_0000000000000004-0:0";
      jbod2 = mkDisk "usb-WDC_WD80_EMAZ-00WJTA0_0000000000000002-0:0";
      jbod3 = mkDisk "usb-WDC_WD80_EZAZ-11TDBA0_0000000000000003-0:0";
      jbod4 = mkDisk "usb-WDC_WD80_EZAZ-11TDBA0_0000000000000001-0:0";
    };

    mdadm.jbod = {
      type = "mdadm";
      level = 5;
      content = {
        type = "luks";
        name = "jbod";
        # Not needed to boot: unlocked on demand via crypttab (./jbod.nix).
        initrdUnlock = false;
        content = {
          type = "lvm_pv";
          vg = "data";
        };
      };
    };

    lvm_vg.data = {
      type = "lvm_vg";
      lvs = lib.mapAttrs (name: size: mkLv size name) lvs;
    };
  };
}
