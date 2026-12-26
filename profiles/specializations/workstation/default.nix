# workstation — interactive desktop/laptop hosts (ge2, gk4, x13): the shared
# GUI + laptop + work base every personal machine runs.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  hyprRdp = inputs.hypr-rdp.packages.${pkgs.stdenv.hostPlatform.system}.hypr-rdp.overrideAttrs (old: {
    # hypr-rdp does not list AWS-LC and zstd, which the current Nixpkgs Rust
    # hooks link as system libraries (its own pkg-config is enough). Still
    # needed 2026-12-07 (hypr-rdp 0.1.9, Nixpkgs c555305): without either the
    # build fails (aws-lc-sys builder panic, libzstd not found).
    buildInputs = (old.buildInputs or [ ]) ++ [
      pkgs.aws-lc
      pkgs.zstd
    ];
    patches = (old.patches or [ ]) ++ [
      (inputs.nixos-config-private.outPath + "/pkgs/hypr-rdp-rotated-output.patch")
    ];
  });
in
{
  imports = [
    ../../base
    ../../features/network
    ../../features/network/fnuc-nix-cache.nix
    ../../features/desktop
    ../../features/diagnostics/reboot-logging.nix

    # Desktop + display manager; these laptops run Hyprland and GNOME under
    # GDM.
    ../../features/desktop/hyprland.nix
    ../../features/desktop/gnome.nix
    ../../features/desktop/gdm.nix

    ../laptop

    ../../../services/scansnap.nix

    # Extra features currently run by all three laptops.
    ../../features/network/snek
    ../../features/network/tor.nix
    ../../features/network/wireshark.nix
    ../../features/development/nrf.nix
    ../../features/desktop/waydroid.nix
    ../../features/work/vpn/openvpn.nix
    ../../features/work/nix-cache.nix

    ../../../services/circus/cli.nix
    ../../../services/monarchctl.nix
    ../../../services/restic
    ../../../services/autoupgrade.nix
  ];

  system.nixosConfigSymlink.enable = true;

  programs.hrworks.enable = true;

  services = {
    # Laptops run no Monit: a Monarch check-in notices a backup that stopped.
    restic.checkin.enable = true;

    # fnuc runs the Scan-button listener and holds the scanner's one connection:
    # scan-pdf and scan-mail run there (a PDF comes back), scan-copy prints it here.
    scansnap.remoteHost = lib.mkDefault "fnuc";

    # fnuc switches the printer on for every job: print through its queue (over
    # NetBird, so it also works away from home; jobs wait until fnuc is reached).
    printing.homePrinter.server = lib.mkDefault "fnuc.${config.domains.netbird}";
  };

  # Install the nixos-upgrade service on laptops, but don't schedule it —
  # unlike servers, laptops upgrade on demand (systemctl start
  # nixos-upgrade.service), not on a timer.
  systemd.timers.nixos-upgrade.enable = false;

  home-manager.users.${config.mainUser.username} = {
    imports = [
      ../../../home-manager/gui/tuxtalk.nix
      ../../../home-manager/ssh-clipboard-peers.nix
    ];
    home.packages = [
      hyprRdp
      # VNC consoles in the terminal (openstack::console --tui).
      pkgs.desktui
      # speed test
      pkgs.blip
    ];
    services.go-hass-agent.enableWorkstationCommands = true;
  };

  # Keep local builds from taking down interactive desktop sessions.
  zramSwap = {
    enable = lib.mkDefault true;
    memoryPercent = lib.mkDefault 50;
    priority = lib.mkDefault 100;
  };

  nix.settings = {
    max-jobs = lib.mkDefault 4;
    cores = lib.mkDefault 4;
  };

  systemd.services.nix-daemon.serviceConfig = {
    CPUWeight = lib.mkDefault 50;
    IOWeight = lib.mkDefault 50;
    MemoryHigh = lib.mkDefault "14G";
    MemoryMax = lib.mkDefault "16G";
    ManagedOOMMemoryPressure = lib.mkDefault "kill";
    ManagedOOMMemoryPressureLimit = lib.mkDefault "60%";
  };
}
