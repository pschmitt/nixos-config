# print-scan-web: the printer and the scanner from a phone, at
# print.<main domain> (opens on printing), scan.<main domain> (opens on
# scanning), office.<main domain> and the host's mesh names. Scan to mail,
# copy, print uploaded PDFs, photos and documents, see the queue.
#
# It runs as the main user, next to scan-listen: it uses that user's scanner
# password and mail account, and pauses the listener while it scans. No
# login: nginx lets in the home LAN and the VPNs only, like the CUPS queue.
# The public names must resolve to the host's LAN address (DNS in the
# private tofu config).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.printScanWeb;
  package = pkgs.print-scan-web;
  meshHosts = config.domains.meshHosts "print";
in
{
  imports = [
    ./print-by-mail.nix
    ./scansnap.nix
  ];

  options.services.printScanWeb = {
    enable = lib.mkEnableOption "the print and scan web page";

    hostNames = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = map (n: "${n}.${config.domains.main}") [
        "print"
        "scan"
        "office"
      ];
      description = "Public names of the page; the first is the vhost, the rest (and the mesh names) aliases.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8797;
      description = "Localhost port of the backend.";
    };

    documents = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Print documents (Word, LibreOffice, text) by turning them into PDFs with LibreOffice.";
    };

    allowFrom = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = lib.optional (config.networking.homeLan.cidr != null) config.networking.homeLan.cidr ++ [
        # NetBird and Tailscale (IPv4)
        "100.64.0.0/10"
        # Unique local IPv6: NetBird, Tailscale and the LAN, never the internet
        "fd00::/8"
      ];
      description = "Client networks nginx lets in; everyone else gets 403.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.services.scansnap.remoteHost == null;
        message = "services.printScanWeb runs on the host that talks to the scanner.";
      }
    ];

    systemd.user.services.print-scan-web = {
      description = "Print and scan web page";
      wantedBy = [ "default.target" ];
      after = [ "scan-listen.service" ];
      # Only the main user has the scanner password and the mail account.
      unitConfig.ConditionUser = config.mainUser.username;
      path = [
        config.services.scansnap.package
        config.services.printing.package
        config.systemd.package
        pkgs.getent
        pkgs.iputils
      ];
      serviceConfig = {
        ExecStart = lib.escapeShellArgs (
          [
            (lib.getExe package)
            "--listen"
            "127.0.0.1:${toString cfg.port}"
            "--printer"
            config.services.printByMail.printer
            "--page"
            "${package}/share/print-scan-web/index.html"
          ]
          ++ lib.optionals config.services.printByMail.enable [
            "--mail-address"
            config.services.printByMail.address
          ]
          ++ lib.optionals cfg.documents [
            "--soffice"
            "${pkgs.libreoffice}/bin/soffice"
          ]
        );
        Restart = "always";
        RestartSec = 5;
        PrivateTmp = true;
      };
    };

    services.nginx.virtualHosts.${builtins.head cfg.hostNames} = {
      serverAliases = builtins.tail cfg.hostNames ++ meshHosts;
      enableACME = true;
      forceSSL = true;
      extraConfig = ''
        ${lib.concatMapStrings (net: "allow ${net};\n") cfg.allowFrom}
        deny all;
      '';
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString cfg.port}";
        recommendedProxySettings = true;
        extraConfig = ''
          client_max_body_size 60m;
          proxy_request_buffering on;
          proxy_read_timeout 300s;
          gzip on;
          gzip_types text/html application/json;
        '';
      };
    };
  };
}
