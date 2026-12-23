{ inputs, lib, ... }:
{
  imports = [
    ../../modules/disko/openstack-luks-btrfs.nix
    ../../profiles/features/headless-cli
    ../../profiles/features/network/roflnet.nix
    ../../profiles/features/network/wireshark.nix
    ../../profiles/features/work/vpn/openvpn.nix
    ../../profiles/specializations/homelab-server/ssh-clipboard.nix
    ../../profiles/specializations/server
    ../../services/autoupgrade-reboot.nix
    ../../services/headless-browsers/browser-daemon.nix
    ../../services/http
    ../../services/luks-ssh-unlock/push-client.nix
    ../../services/monarchctl.nix
    ../../services/teams-live.nix
    ../../services/tmux-harness-web-client.nix
    ../../services/tmux-harnessd.nix
    inputs.nixos-config-private.nixosModules.console

    ./hardware.nix
    ./home-manager.nix
    ./hrworks.nix
    ./luks-data.nix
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

  hardware.disko.openstack.rootDiskId =
    (builtins.fromJSON (builtins.readFile ./tf-vars.json)).disks.root.id;

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "26.11";
}
