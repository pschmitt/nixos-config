# Android 17 rooted with KernelSU, without the Play Store.
{
  imports = [
    ../../profiles/specializations/rofl-droid

    ./prompt.nix
  ];

  services.android-emulator = {
    playStore = false;
    root.enable = true;
    # services.adbhub.devices.rofl-droid-02 on the hub
    adbTunnel.port = 15568;
  };

  system.autoUpgrade.dates = "08:00";

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "26.11";
}
