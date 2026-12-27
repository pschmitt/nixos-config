{ lib, ... }:
{
  imports = [ ../../profiles/features/nix-build-limits.nix ];

  # Small VM: one job at a time, on all cores. 40% of its memory would not
  # leave enough for the evaluation.
  nix.settings = {
    max-jobs = 1;
    cores = 0;
  };

  systemd.services =
    lib.genAttrs
      [
        "nix-daemon"
        "nixos-upgrade"
      ]
      (_name: {
        serviceConfig.MemoryMax = "70%";
      });
}
