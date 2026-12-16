{ lib, ... }:
{
  # https://search.nixos.org/options?channel=unstable&type=options&query=system.autoUpgrade
  system.autoUpgrade = {
    enable = true;
    flake = "github:pschmitt/nixos-config";
    # --upgrade only updates channels; with a flake it does nothing but warn.
    upgrade = false;
    flags = [
      # FIXME auto-accept nixConfig.extra-substituters from flake.nix
      "--accept-flake-config"

      # fall back to building locally if substitutes fail
      "--fallback"
    ];

    dates = lib.mkDefault "02:30";
    randomizedDelaySec = lib.mkDefault "7200";
    fixedRandomDelay = lib.mkDefault true;

    allowReboot = false;
    rebootWindow = {
      lower = "02:00";
      upper = "07:00";
    };
  };
}
