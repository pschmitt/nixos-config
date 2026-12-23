# Tells when the phone runs an old Nix system and CI published a newer one. It only
# shows a notification, on unmetered Wi-Fi, where an upgrade is possible; the
# upgrade itself starts with a tap.
{ lib, pkgs, ... }:
let
  notice = pkgs.writeShellApplication {
    name = "termuxpp-system-notice";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = builtins.readFile ./scripts/system-notice.sh;
  };
in
{
  home.packages = [ notice ];

  nixpp.timers.system-notice = {
    description = "Notice when the Nix system is out of date";
    schedule = "0 10 * * *";
    persistent = true;
    exact = false;
    conditions.Network = "unmetered";
    command = lib.getExe notice;
    timeout = "2m";
  };
}
