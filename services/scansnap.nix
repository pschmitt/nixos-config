# The ScanSnap iX500, scanned over Wi-Fi (no ScanSnap Home), with
# pkgs.scan-tools. Put paper in the feeder first:
#
#   scan-pdf                   scan into a PDF (blank pages dropped, OCR, upright)
#   scan-copy [-n COPIES]      scan and print on the home printer: the copier
#   scan-mail ADDRESS          scan and mail the PDF (from scanner@)
#   scan-listen                one PDF per press of the scanner's Scan button
#
# The scanner serves one connection at a time, and the listener holds it. So
# one host talks to the scanner (services.scansnap.listener.enable); the
# others set services.scansnap.remoteHost and run their scans there over SSH,
# where scan-pdf pauses the listener while it scans. Only that host needs the
# scanner's Wi-Fi password (a shared SOPS secret).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.scansnap;
  local = cfg.remoteHost == null;
  scan-tools = pkgs.scan-tools.override {
    passwordFile = if local then config.sops.secrets."scan-copy/password".path else "";
    listener = cfg.listener.enable;
    remote = if local then "" else cfg.remoteHost;
    # An alias of this host's mail account (msmtp's default).
    mailFrom = "Scanner <scanner@${config.domains.main}>";
  };
in
{
  imports = [ ../profiles/features/brother-printer.nix ];

  options.services.scansnap = {
    package = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = scan-tools;
      description = "scan-tools as configured here, for other services (print-scan-web).";
    };

    listener.enable = lib.mkEnableOption "the scan-listen user service (Scan button to PDF in ~/Documents/Incoming/local)";

    remoteHost = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "scanbox";
      description = ''
        SSH host that talks to the scanner. scan-pdf and scan-mail run there
        (scan-copy prints here what scan-pdf brought back); null talks to the
        scanner from this host.
      '';
    };
  };

  config = {
    assertions = [
      {
        assertion = !cfg.listener.enable || local;
        message = "services.scansnap: the listener host talks to the scanner itself; do not set remoteHost there.";
      }
    ];

    sops.secrets."scan-copy/password" = lib.mkIf local {
      owner = config.mainUser.username;
    };

    environment.systemPackages = [ scan-tools ] ++ lib.optional local pkgs.scansnack;

    # The scanner reports Scan-button presses (and its power-on notice) as UDP
    # datagrams to the registered host: new flows, which the firewall drops.
    # 55265 is scansnack's default host port (ix500.json), 53220 the startup one.
    networking.firewall.allowedUDPPorts = lib.mkIf cfg.listener.enable [
      53220
      55265
    ];

    systemd.user.services.scan-listen = lib.mkIf cfg.listener.enable {
      description = "ScanSnap iX500: Scan button to PDF";
      wantedBy = [ "default.target" ];
      # Only the main user can read the password (and owns the inbox).
      unitConfig.ConditionUser = config.mainUser.username;
      serviceConfig = {
        ExecStart = lib.getExe' scan-tools "scan-listen";
        # The scanner is often off (the power socket times out): keep trying.
        Restart = "always";
        RestartSec = 30;
      };
    };
  };
}
