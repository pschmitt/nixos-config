# EDGE inference guest (one A100 40GB). Not a rofl-style cloud VM: the site's
# network has no inbound path. wiit-edge-002 has a direct uplink now (no
# egress proxy), so the guest joins NetBird. It is installed in
# place on an OpenStack guest with a LUKS btrfs root; the unlock controller
# in the private repository drives the initrd SSH unlock.
{ lib, modulesPath, ... }:
{
  imports = [
    "${modulesPath}/virtualisation/openstack-config.nix"
    ../../modules/disko/openstack-luks-btrfs.nix
    ../../profiles/base
    ../../profiles/features/network/netbird.nix
    ../../services/autoupgrade.nix
    # A new NVIDIA driver under the running module leaves the GPUs unusable
    # (CDI fails, vLLM stops) until a reboot: reboot after upgrades, but only
    # once the unlock controller has collected the new initrd baseline.
    ../../services/autoupgrade-reboot.nix
    ../../services/edge-inference.nix
    ../../services/edge-inference/single-a100-40gb.nix
    ../../services/initrd-luks-ssh-unlock.nix
    ../../services/luks-ssh-unlock/push-client.nix
  ];

  # The image module leaves the name to the metadata service; pin it.
  networking.hostName = lib.mkForce "edif-02";

  # Non-ephemeral NetBird peer in the wiit-edge group (plus servers, cloud).
  services.netbird.setupKeyName = "wiit-edge";

  # Shares wiit-edge-002's uplink with edif-01 (02:00): a fixed slot three
  # hours later, no random delay.
  system.autoUpgrade = {
    dates = "05:00";
    randomizedDelaySec = "0";
  };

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

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "26.11";
}
