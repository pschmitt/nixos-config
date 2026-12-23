# Android emulator for adbhub. An OpenStack guest on wiit-edge-002, whose
# hypervisors pass vmx through (the emulator needs /dev/kvm). The site has a
# direct uplink but no inbound path: SSH goes over the mesh, and the unlock
# controller in the private repository drives the initrd SSH unlock.
{
  imports = [
    ../../modules/disko/openstack-luks-btrfs.nix
    ../../profiles/specializations/server
    ../../services/autoupgrade-reboot.nix
    ../../services/luks-ssh-unlock/push-client.nix

    ./adb-tunnel.nix
    ./emulator.nix
    ./hardware.nix
    ./prompt.nix
  ];

  # The default push user (luks-ssh-unlock-push-<host>) is longer than the
  # 31 characters Linux allows; the controller uses the same name.
  services.luks-ssh-unlock.activationScript.push.user = "luks-push-rofl-droid-01";

  # Shares wiit-edge-002's uplink with edif-01 (02:00) and edif-02 (05:00): a
  # fixed slot of its own, no random delay.
  system.autoUpgrade = {
    dates = "07:00";
    randomizedDelaySec = "0";
  };

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "26.11";
}
