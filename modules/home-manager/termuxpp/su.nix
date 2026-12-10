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
in
{
  # The guest has no su or sudo of its own; these run the device's root su on
  # the Android side. On a device without root they fail like a missing su.
  home.packages = [
    su
    sudo
  ];
}
