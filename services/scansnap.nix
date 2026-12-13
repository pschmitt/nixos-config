# Photocopier: the ScanSnap iX500 is scanned over Wi-Fi (no ScanSnap Home) and
# the pages are printed on the home printer's CUPS queue.
#
#   scan-copy [-n COPIES] [-d] [-c]   put paper in the feeder first
#
# The scanner's Wi-Fi password is a shared SOPS secret.
{ config, pkgs, ... }:

let
  passwordFile = config.sops.secrets."scan-copy/password".path;
in
{
  imports = [ ../profiles/features/brother-printer.nix ];

  sops.secrets."scan-copy/password" = {
    owner = config.mainUser.username;
  };

  environment.systemPackages = [
    pkgs.scansnack
    (pkgs.scan-copy.override { inherit passwordFile; })
  ];
}
