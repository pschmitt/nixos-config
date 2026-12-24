# EDGE inference guest (edif-*): a GPU VM on an EDGE site, installed in place
# on an existing OpenStack guest with a LUKS btrfs root. Not a rofl-style cloud
# VM: the site's network has no inbound path. The unlock controller in the
# private repository drives the initrd SSH unlock.
#
# The host sets its name, upgrade slot, model settings and stateVersion.
{ lib, modulesPath, ... }:
{
  imports = [
    "${modulesPath}/virtualisation/openstack-config.nix"
    ../../../modules/disko/openstack-luks-btrfs.nix
    ../../base
    ../../../services/autoupgrade.nix
    # A new NVIDIA driver under the running module leaves the GPUs unusable
    # (CDI fails, vLLM stops) until a reboot: reboot after upgrades, but only
    # once the unlock controller has collected the new initrd baseline.
    ../../../services/autoupgrade-reboot.nix
    ../../../services/edge-inference.nix
    ../../../services/initrd-luks-ssh-unlock.nix
    ../../../services/luks-ssh-unlock/push-client.nix
  ];

  # Guests can share a site's uplink, and a vLLM image is ~26 GB: every host
  # gets a fixed slot (system.autoUpgrade.dates), without a random delay.
  system.autoUpgrade.randomizedDelaySec = "0";

  # The guest boots in BIOS mode. Disko provides a BIOS boot partition and
  # a separate /boot filesystem; install GRUB on the root disk.
  hardware.biosBoot = true;
  boot.loader.grub = {
    # Disko supplies /dev/vda through grub.devices.
    device = lib.mkForce "";
    efiSupport = lib.mkForce false;
    efiInstallAsRemovable = lib.mkForce false;
  };

  # This guest has an ephemeral root disk without a stable by-id symlink.
  # The persistent inference volume is separate and must never be formatted.
  # The shared layout requires an ID even when its device is overridden.
  hardware.disko.openstack.rootDiskId = "unused";
  disko.devices.disk.system.device = lib.mkForce "/dev/vda";
  fileSystems."/" = {
    device = lib.mkForce "/dev/mapper/encrypted";
    fsType = lib.mkForce "btrfs";
    autoResize = lib.mkForce false;
  };
  boot.growPartition = lib.mkForce false;

  # The base profile's container feature defaults to Docker; vLLM runs in
  # podman here (CDI GPU passthrough).
  virtualisation = {
    docker.enable = lib.mkForce false;
    oci-containers.backend = lib.mkForce "podman";
  };

  services.edgeInference.enable = true;
}
