# EDGE inference guest (one A100 40GB). Not a rofl-style cloud VM: the site's
# network has no inbound path. wiit-edge-002 has a direct uplink now (no
# egress proxy), so the guest joins NetBird. It is installed in
# place on an OpenStack guest with a LUKS btrfs root; the unlock controller
# in the private repository drives the initrd SSH unlock.
{ lib, ... }:
{
  imports = [
    ../../profiles/features/network/netbird.nix
    ../../profiles/specializations/edge-inference-guest
    ../../services/edge-inference/single-a100-40gb.nix
  ];

  # The image module leaves the name to the metadata service; pin it.
  networking.hostName = lib.mkForce "edif-02";

  # Non-ephemeral NetBird peer in the wiit-edge group (plus servers, cloud).
  services.netbird.setupKeyName = "wiit-edge";

  # Shares wiit-edge-002's uplink with edif-01 (02:00): a fixed slot three
  # hours later, no random delay.
  system.autoUpgrade.dates = "05:00";

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "26.11";
}
