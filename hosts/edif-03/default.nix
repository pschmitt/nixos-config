# EDGE inference guest (one A100 40GB). Not a rofl-style cloud VM: the site's
# network has no inbound path and only an egress proxy. It is installed in
# place on an OpenStack guest with a LUKS btrfs root; the unlock controller
# in the private repository drives the initrd SSH unlock.
{ lib, ... }:
{
  imports = [
    ../../profiles/specializations/edge-inference-guest
    ../../services/edge-inference/single-a100-40gb.nix
  ];

  # The image module leaves the name to the metadata service; pin it.
  networking.hostName = lib.mkForce "edif-03";

  # Own egress proxy (wiit-edge-001); a fixed slot between edif-01 (02:00)
  # and edif-02 (05:00).
  system.autoUpgrade.dates = "03:30";

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "26.11";
}
