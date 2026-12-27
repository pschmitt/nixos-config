{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
{
  hardware.cattle = false;

  # Noctalia is the default Quickshell bar on all laptops; its configuration
  # lives in home-manager/gui/noctalia-shell.nix.
  home-manager.users.${config.mainUser.username}.programs = {
    noctalia.enable = true;
    # rbw-agent's virtual OpenPGP cards, and scdaemon reading cards through
    # pcscd (rbw docs/gpg.md).
    rbw.gpgCard.enable = true;
  };

  # The vault's GPG keys as virtual OpenPGP smartcards: pcscd with
  # vsmartcard's vpcd reader.
  programs.rbw.gpgCard.enable = true;

  imports = [
    inputs.hardware.nixosModules.common-pc-laptop
    inputs.rbw.nixosModules.gpg-card

    ../../../services/bitwarden.nix
    ../../../services/kmscon.nix
    ../../../services/nfs/nfs-client-all.nix
    ../../../services/nix-distributed-build.nix

    ../../features/network/sshfs.nix
    ../../features/network/ha-sshfs.nix

    ../../features/network/wifi.nix
    ./a11y.nix
    ./firewall.nix
    ../../hardware/fan-control.nix
    ./initrd-network.nix
    ./helixnotes.nix
    ./noisetorch.nix
    ./network.nix
    ./power-profiles-daemon.nix
    ./restic.nix
    ./syncthing.nix
  ];

  # https://www.freedesktop.org/software/systemd/man/latest/logind.conf.html
  services = {
    logind.settings.Login = {
      HandlePowerKey = lib.mkDefault "suspend"; # default is "poweroff"
      HandleLidSwitchExternalPower = lib.mkDefault "suspend";
    };

    # live tree of systemd jobs on the boot and shutdown console
    bootvine = {
      enable = true;
      # newer release than the one in our nixpkgs
      package = pkgs.master.bootvine;
    };

    # firmware updates
    fwupd.enable = true;

    # Keep Syncthing from pinning cores or spinning up fans on laptops.
    syncthing.managed.resourceLimits = {
      enable = lib.mkDefault true;
      # One core of many. Less starves the database: scans and API requests
      # then take minutes and use the CPU for longer.
      cpuQuota = lib.mkDefault "100%";
    };
  };

  services.ppd-react = {
    stopSystemdUnitsOnPowerSaver = [
      "restic-backups-main.timer"
      "restic-backups-main.service"
      "syncthing.service"
    ];
    resumeSystemdUnitsOnPowerSaverExit = [
      "restic-backups-main.timer"
      "syncthing.service"
    ];
    stopUserSystemdUnitsOnPowerSaver = [
      "localsearch-3.service"
    ];
    resumeUserSystemdUnitsOnPowerSaverExit = [
      "localsearch-3.service"
    ];
  };

  services.kmscon.config."font-size" = 30;
}
