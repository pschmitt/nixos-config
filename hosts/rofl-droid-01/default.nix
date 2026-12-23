# Android 17 with the Play Store, unrooted.
{
  imports = [
    ../../profiles/specializations/rofl-droid

    ./prompt.nix
  ];

  services.android-emulator = {
    # services.adbhub.devices.rofl-droid-01 on the hub
    adbTunnel.port = 15567;
  };

  system.autoUpgrade.dates = "07:00";

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "26.11";
}
