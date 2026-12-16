# Reboot after an upgrade that changes the kernel, initrd or kernel modules,
# within the reboot window of ./autoupgrade.nix. Only for hosts whose LUKS
# root is unlocked remotely.
{ lib, ... }:
{
  system.autoUpgrade.allowReboot = lib.mkForce true;
}
