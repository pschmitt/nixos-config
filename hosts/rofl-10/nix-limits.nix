{ lib, ... }:
let
  # Fail the build instead of starving the services: this host has no swap, and
  # a stall of 30 seconds makes the watchdog reset it.
  limits = {
    CPUWeight = 20;
    IOWeight = 20;
    MemoryMax = "12G";
  };
in
{
  # The defaults run one job per core, each using every core.
  nix.settings = {
    max-jobs = 2;
    cores = 4;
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
