{ lib, ... }:
{
  imports = [ ../../profiles/features/nix-build-limits.nix ];

  # Small VM: never compile here. The rworker gateway leases a native ARM
  # builder (services/rworker-builder-client.nix in the private repository),
  # and nixos-upgrade fails instead of building locally without it.
  nix.settings = {
    max-jobs = 0;
    cores = 0;
  };
  system.autoUpgrade.offloadBuilds = true;

  # 40% of its memory would not leave enough for the evaluation.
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
