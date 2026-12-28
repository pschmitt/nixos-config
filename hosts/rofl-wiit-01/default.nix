{ inputs, lib, ... }:
{
  imports = [
    ../../profiles/features/headless-cli
    ../../profiles/features/network/roflnet.nix
    ../../profiles/features/network/wireshark.nix
    ../../profiles/features/work/vpn/openvpn.nix
    ../../profiles/specializations/homelab-server/ssh-clipboard.nix
    ../../profiles/specializations/openstack-vm
    ../../profiles/specializations/server
    ../../services/headless-browsers/browser-daemon.nix
    ../../services/http
    ../../services/monarchctl.nix
    ../../services/teams-live.nix
    ../../services/tmux-harness-web-client.nix
    ../../services/tmux-harness-web.nix
    ../../services/tmux-harnessd.nix
    inputs.nixos-config-private.nixosModules.console

    ./hardware.nix
    ./home-manager.nix
    ./hrworks.nix
    ./prompt.nix
    ./routing.nix
    ./syncthing.nix
    ./vpn.nix
  ];

  services = {
    # The shared browser-daemon module defaults to 10 sessions: this host also
    # routes the WIIT VPN, so keep the browser load modest.
    browser-daemon = {
      maxSessions = lib.mkForce 5;
      nodeGroups = [ "cloud" ];
    };

    # The default push user (luks-ssh-unlock-push-<host>) is longer than the
    # 31 characters Linux allows; the controllers use the same name (fleet.nix).
    luks-ssh-unlock.activationScript.push.user = "luks-push-rofl-wiit-01";
  };

  hardware.disko.openstack = {
    tfVarsFile = ./tf-vars.json;
    data = {
      enable = true;
      subvolumes."@home" = "/home";
    };
  };
  # /home lives on the (larger) data volume, not on the root disk's @home.
  disko.devices.disk.system.content.partitions.luks.content.content.subvolumes."@home".mountpoint =
    lib.mkForce null;

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "26.11";
}
