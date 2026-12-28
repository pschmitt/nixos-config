{
  imports = [
    ../../profiles/features/label-printer.nix
    ../../profiles/features/network/ha-sshfs.nix
    ../../profiles/features/secure-boot.nix
    ../../services/headless-browsers/browser-daemon.nix
    ../../profiles/specializations/homelab-server
    ../../services/codex-ha-bridge.nix
    ../../services/go-hass-agent.nix
    ../../services/harmonia.nix
    ../../services/scansnap.nix
    ../../services/tmux-harness-web-client.nix
    ../../services/tmux-harness-web.nix

    ./adbhub.nix
    ./adguardhome.nix
    ./authorized-keys.nix
    ./backups.nix
    ./browser-daemon.nix
    ./disk-config.nix
    ./hardware-configuration.nix
    ./home-manager.nix
    ./hypruse-remote.nix
    ./jbod.nix
    ./maoline.nix
    ./memory-snapshot.nix
    ./monit.nix
    ./networking.nix
    ./nix-cache-mirror.nix
    ./postamt.nix
    ./printing.nix
    ./prompt.nix
    ./resource-control.nix
    ./services.nix
    ./spoofoogle.nix
    ./zsh.nix
  ];

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "25.11";
}
