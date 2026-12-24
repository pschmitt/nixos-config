# OpenStack VM (the rofl hosts), used next to the server role: LUKS btrfs root
# unlocked over SSH in the initrd, reboot after upgrades once a controller
# confirmed the new initrd. The host points
# hardware.disko.openstack.tfVarsFile at its tf-vars.json.
#
# The server role is not imported here: one level deeper, its modules merge
# after the host's own, which reorders packages, firewall rules and backup
# paths.
{
  imports = [
    ../../../modules/disko/openstack-luks-btrfs.nix
    ../../../modules/disko/openstack-luks-data.nix
    ../../../services/autoupgrade-reboot.nix
    ../../../services/luks-ssh-unlock/push-client.nix
  ];

  hardware.serverType = "openstack";
}
