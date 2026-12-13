# Photocopier: the ScanSnap iX500 is scanned over Wi-Fi (no ScanSnap Home) and
# the pages are printed on the home printer's CUPS queue.
#
#   scan-copy [-n COPIES] [-D] [-c]   put paper in the feeder first
#   scan-pdf                          the same, into a PDF (blank pages dropped, OCR)
#   scan-listen                       one PDF per press of the scanner's Scan button
#
# The scanner's Wi-Fi password is a shared SOPS secret. The scanner serves one
# connection at a time, so only one host should run the listener service; a
# normal scan-copy pauses it while it scans.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  passwordFile = config.sops.secrets."scan-copy/password".path;
  scan-copy = pkgs.scan-copy.override {
    inherit passwordFile;
    listener = config.services.scansnap.listener.enable;
  };
in
{
  imports = [ ../profiles/features/brother-printer.nix ];

  options.services.scansnap.listener.enable =
    lib.mkEnableOption "the scan-listen user service (Scan button to PDF in ~/Documents/Incoming/local)";

  config = {
    sops.secrets."scan-copy/password" = {
      owner = config.mainUser.username;
    };

    environment.systemPackages = [
      pkgs.scansnack
      scan-copy
    ];

    # The scanner reports Scan-button presses (and its power-on notice) as UDP
    # datagrams to the registered host: new flows, which the firewall drops.
    # 55265 is scansnack's default host port (ix500.json), 53220 the startup one.
    networking.firewall.allowedUDPPorts = lib.mkIf config.services.scansnap.listener.enable [
      53220
      55265
    ];

    systemd.user.services.scan-listen = lib.mkIf config.services.scansnap.listener.enable {
      description = "ScanSnap iX500: Scan button to PDF";
      wantedBy = [ "default.target" ];
      # Only the main user can read the password (and owns the inbox).
      unitConfig.ConditionUser = config.mainUser.username;
      serviceConfig = {
        ExecStart = lib.getExe' scan-copy "scan-listen";
        # The scanner is often off (the power socket times out): keep trying.
        Restart = "always";
        RestartSec = 30;
      };
    };
  };
}
