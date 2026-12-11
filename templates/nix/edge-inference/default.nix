# EDGE inference guest. Built into an OpenStack image and deployed in place;
# there is no disk-config (the image module owns the root filesystem).
{ lib, modulesPath, ... }:
{
  imports = [
    "${modulesPath}/../maintainers/scripts/openstack/openstack-image.nix"
    ../../profiles/base
    ../../services/edge-inference.nix
  ];

  # The image module leaves the name to the metadata service; pin it.
  networking.hostName = lib.mkForce "${REPLACEME}";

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
