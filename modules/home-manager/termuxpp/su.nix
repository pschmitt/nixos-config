{ inputs, pkgs, ... }:
let
  inherit (inputs.termuxpp.lib.nixpp.packagesFor pkgs) nixpp;

  su = pkgs.writeShellApplication {
    name = "su";
    runtimeInputs = [ nixpp ];
    text = builtins.readFile ./scripts/su.sh;
  };

  sudo = pkgs.writeShellApplication {
    name = "sudo";
    runtimeInputs = [ su ];
    text = builtins.readFile ./scripts/sudo.sh;
  };

  # Reboots the device (not just the guest): Android's reboot as root, so
  # `reboot recovery`, `reboot bootloader` and `reboot -p` work as usual.
  reboot = pkgs.writeShellApplication {
    name = "reboot";
    runtimeInputs = [ sudo ];
    text = ''
      exec sudo -A /system/bin/reboot "$@"
    '';
  };
in
{
  # The guest has no su, sudo or reboot of its own; these run the device's
  # root su on the Android side. Without root they fail like a missing su.
  home.packages = [
    reboot
    su
    sudo
  ];
}
