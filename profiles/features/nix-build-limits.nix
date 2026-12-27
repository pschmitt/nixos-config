# Keep Nix from starving the services of a host that is not a build node.
{ lib, ... }:
let
  # Fail the build instead of the host: the servers have no swap, and the
  # watchdog resets one that stalls for 30 seconds. The limit also covers
  # evaluating the configuration, which takes up to 4.5 GiB.
  limits = {
    CPUWeight = lib.mkDefault 20;
    IOWeight = lib.mkDefault 20;
    MemoryMax = lib.mkDefault "40%";
  };
in
{
  # Nix defaults to one job per core, each using every core.
  nix.settings = {
    max-jobs = lib.mkDefault 2;
    cores = lib.mkDefault 4;
  };

  # nixos-upgrade runs as root and builds in its own cgroup, not in the
  # daemon's, so both need the limits.
  systemd.services =
    lib.genAttrs
      [
        "nix-daemon"
        "nixos-upgrade"
      ]
      (_name: {
        serviceConfig = limits;
      });
}
