# Optional data volume of the OpenStack rofl VMs: a LUKS-encrypted btrfs volume
# beside the root disk (openstack-luks-btrfs.nix), unlocked in the initrd with
# a key file from the root filesystem.
{ config, lib, ... }:
let
  cfg = config.hardware.disko.openstack.data;
in
{
  imports = [ ./openstack-luks-btrfs.nix ];

  options.hardware.disko.openstack.data = {
    enable = lib.mkEnableOption "the encrypted data volume";
    diskId = lib.mkOption {
      type = lib.types.str;
      default = config.hardware.disko.openstack.tfVars.disks.data.id;
      defaultText = lib.literalMD "`disks.data.id` from {option}`hardware.disko.openstack.tfVarsFile`";
      description = "Id of the data volume, as in /dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_<id>.";
    };
    subvolumes = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {
        "@data" = "/mnt/data";
      };
      description = "Btrfs subvolumes (name to mountpoint) on the data volume.";
    };
    srvSymlink = lib.mkEnableOption "/srv as a symlink to /mnt/data/srv";
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        disko.devices.disk.data = {
          device = "/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_${cfg.diskId}";
          # Never format it: it outlives the VM.
          destroy = lib.mkForce false;
          type = "disk";
          content = {
            type = "gpt";
            partitions.luks = {
              size = "100%";
              content = {
                type = "luks";
                name = "data-encrypted";
                settings = {
                  keyFile = "/tmp/disk-2.key";
                  allowDiscards = true;
                };
                content = {
                  type = "btrfs";
                  extraArgs = [ ];
                  subvolumes = lib.mapAttrs (_: mountpoint: {
                    inherit mountpoint;
                    mountOptions = [
                      "compress=zstd"
                      "noatime"
                    ];
                  }) cfg.subvolumes;
                };
              };
            };
          };
        };

        # /tmp/disk-2.key exists only during the installation.
        boot.initrd.luks.devices.data-encrypted.keyFile =
          lib.mkForce "/sysroot/etc/crypttab.d/keyfiles/data";
      }

      (lib.mkIf cfg.srvSymlink {
        # systemd's home.conf ships "q /srv", which duplicates the /srv symlink below
        # and makes systemd-tmpfiles --clean exit 73. Keep only the /home rule.
        environment.etc."tmpfiles.d/home.conf".text = lib.mkForce "Q /home 0755 - - -\n";

        systemd.tmpfiles.rules = [ "L+ /srv - - - - /mnt/data/srv" ];
      })
    ]
  );
}
