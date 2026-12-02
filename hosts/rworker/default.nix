# rworker: a disposable Nix remote builder for nixbot, booted from an
# OpenStack image and created/deleted on demand by the autoscaler on the
# nixbot host. See README.md.
#
# Not built with mkHost: it carries no secrets and no sops age key, so it
# must not import profiles/base. Everything it needs at runtime (the NetBird
# setup key and the Tailscale auth key) arrives once through the OpenStack
# user-data; rworker's workerControl module takes the name and keys from
# there and joins both overlays.
{ inputs, ... }:
{
  imports = [
    ./builder.nix
    ./glance.nix
    inputs.rworker.nixosModules.workerImage
    inputs.rworker.nixosModules.workerControl
    ./image.nix
  ];

  # The client name other modules of this image refer to
  # (hosts/rworker-browser-daemon).
  rworker.worker.control.netbird.clientName = "netbird-io";

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "26.11";
}
