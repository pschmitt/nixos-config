# EDGE inference guest (dual A100). Not a rofl-style cloud VM: the site's
# network has no inbound path and only an egress proxy, so the host boots the
# OpenStack image built from this configuration and is deployed in place
# (see tofu/edge-inference in the private repository).
{ lib, modulesPath, ... }:
{
  imports = [
    "${modulesPath}/../maintainers/scripts/openstack/openstack-image.nix"
    ../../profiles/base
    ../../services/edge-inference.nix
  ];

  # The image module leaves the name to the metadata service; pin it.
  networking.hostName = lib.mkForce "edif-01";

  # The image boots BIOS from an MBR disk without an ESP: GRUB on /dev/vda
  # (set by the image module), not the base profile's systemd-boot or
  # EFI-capable GRUB.
  hardware.biosBoot = true;
  boot.loader.grub = {
    efiSupport = lib.mkForce false;
    efiInstallAsRemovable = lib.mkForce false;
  };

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
