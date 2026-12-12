# EDGE inference guest. Not a rofl-style cloud VM: the site's network has no
# inbound path and only an egress proxy. The OpenStack guest is created
# outside of this repository and installed in place with a LUKS btrfs root
# (see services/initrd-luks-ssh-unlock.nix and the unlock controller in the
# private repository). Pick the GPU settings by importing one of
# services/edge-inference/*.nix, or leave the dual A100 defaults.
{ lib, modulesPath, ... }:
{
  imports = [
    "${modulesPath}/virtualisation/openstack-config.nix"
    ../../modules/disko/openstack-luks-btrfs.nix
    ../../profiles/base
    ../../services/edge-inference.nix
    ../../services/initrd-luks-ssh-unlock.nix
  ];

  # The image module leaves the name to the metadata service; pin it.
  networking.hostName = lib.mkForce "${REPLACEME}";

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
