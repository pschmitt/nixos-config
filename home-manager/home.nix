{
  config,
  inputs,
  lib,
  # Import-gating facts come via specialArgs (set by the NixOS bridge in
  # ./default.nix) to avoid a config-in-imports infinite recursion.
  guiEnable ? false,
  bluetoothEnable ? false,
  # A TermuxPP phone's guest (Android, no systemd): it gets the shared
  # layer and ./termuxpp instead of the full Linux host setup.
  termuxppEnable ? false,
  ...
}:
{
  imports = lib.concatLists [
    (lib.optionals (!termuxppEnable) [
      ./base.nix
      # services.browser-daemon-local (the local tab API's server); only
      # declares options until a host enables it (browser node hosts do).
      inputs.browser-daemon.homeManagerModules.default
      ./sops.nix
      ./ssh.nix
      ./ssh-clipboard.nix
      ./work
      ./yadm.nix
    ])
    [ ./common.nix ]
    (lib.optional termuxppEnable ./termuxpp)
    (lib.optional bluetoothEnable ./bluetooth.nix)
    (lib.optional guiEnable ./tracker.nix)
    (lib.optional guiEnable ./gui)
  ];

  # The home.stateVersion option does not have a default and must be set
  home.stateVersion = config.host.stateVersion;
}
