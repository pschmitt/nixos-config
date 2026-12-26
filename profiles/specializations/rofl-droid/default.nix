# An Android emulator host for adbhub (services.android-emulator). OpenStack
# guests on wiit-edge-002, whose hypervisors pass vmx through (the emulator
# needs /dev/kvm). The site has a direct uplink but no inbound path: SSH goes
# over the mesh, and the unlock controller in the private repository drives the
# initrd SSH unlock.
{ config, lib, ... }:
{
  imports = [
    ../../../modules/disko/openstack-luks-btrfs.nix
    ../../../services/autoupgrade-reboot.nix
    ../../../services/luks-ssh-unlock/push-client.nix
    ../server

    ./hardware.nix
  ];

  services = {
    android-emulator = {
      enable = true;
      adbTunnel = {
        enable = true;
        hub = "fnuc";
      };
    };

    # The default push user (luks-ssh-unlock-push-<host>) is longer than the
    # 31 characters Linux allows; the controller uses the same name.
    luks-ssh-unlock.activationScript.push.user = "luks-push-${config.networking.hostName}";
  };

  # The hosts share the site's uplink with edif-01 (02:00) and edif-02 (05:00):
  # each sets a fixed slot of its own in `dates`. Those slots are outside the
  # default reboot window, and nothing here minds a reboot: allow it any time.
  system.autoUpgrade = {
    randomizedDelaySec = "0";
    rebootWindow = lib.mkForce null;
  };
}
