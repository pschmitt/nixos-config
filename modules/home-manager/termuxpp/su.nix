{ inputs, pkgs, ... }:
let
  inherit (inputs.termuxpp.lib.nixpp.packagesFor pkgs) nixpp;
in
{
  # The guest has no su of its own; this one runs the device's root su on the
  # Android side. On a device without root it fails like a missing su would.
  home.packages = [
    (pkgs.writeShellApplication {
      name = "su";
      runtimeInputs = [ nixpp ];
      text = builtins.readFile ./scripts/su.sh;
    })
  ];
}
