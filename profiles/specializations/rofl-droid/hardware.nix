{ lib, ... }:
{
  hardware = {
    # Throw-away: no backups and no mail account.
    cattle = true;
    serverType = "openstack";
    # The root disk is the flavor's own, without a stable by-id symlink. The
    # shared layout requires an id even when its device is overridden.
    disko.openstack.rootDiskId = "unused";
  };
  disko.devices.disk.system.device = lib.mkForce "/dev/vda";

  boot.kernelModules = [ "kvm-intel" ];

  # Non-ephemeral NetBird peer in the wiit-edge group (plus servers, cloud).
  services.netbird.setupKeyName = lib.mkForce "wiit-edge";

  # i440fx machine type
  networking.nat.externalInterface = "ens3";
}
