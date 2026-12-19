# print-scan-web: the printer and the scanner from a phone, at
# print.<main domain> (opens on printing), scan.<main domain> (opens on
# scanning), office.<main domain> and the host's mesh names. Scan to mail,
# copy, print uploaded PDFs, photos and documents, see and cancel jobs, and
# switch the printer/scanner socket (a scan switches it on by itself).
#
# It runs as the main user, next to scan-listen: it uses that user's scanner
# password and mail account, and pauses the listener while it scans. No
# login on the home LAN (anonymousFrom: nginx tells the app with
# X-Office-Anonymous), except for the scans filed on the server (/api/inbox).
# Everyone else (the VPNs, and the load balancer, which comes in over the
# mesh) needs the app's Kanidm sign-in (office-users) for everything.
# At home the public names resolve to the host (the router's DNS); elsewhere
# they reach the load balancer (services/http/print-scan.nix).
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

    powerSwitch = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default =
        if config.services.printing.homePrinter.autoPower.enable then
          config.services.printing.homePrinter.autoPower.switch
        else
          null;
      defaultText = lib.literalExpression "the printer's autoPower switch, if enabled";
      description = "Home Assistant switch of the socket the printer and the scanner hang on; null: no power control.";
    };

    kanidmGroup = lib.mkOption {
      type = lib.types.str;
      default = "office-users";
      description = "Kanidm group whose members may use the page (and see the scans filed on the server).";
    };

    anonymousFrom = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = lib.optional (config.networking.homeLan.cidr != null) config.networking.homeLan.cidr;
      defaultText = lib.literalExpression "[ config.networking.homeLan.cidr ]";
      description = "Client networks that may print and scan without signing in (not the scans filed on the server).";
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
      {
        assertion = cfg.powerSwitch == null || config.networking.homeLan.homeAssistant != null;
        message = "services.printScanWeb.powerSwitch needs networking.homeLan.homeAssistant.";
      }
    ];

    # The same token the printer's autoPower uses, readable by the main user.
    sops.secrets."print-scan-web/ha-token" = lib.mkIf (cfg.powerSwitch != null) {
      key = "home-assistant/token";
      owner = config.mainUser.username;
    };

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
        # pdftotext: names scans after their first line
        pkgs.poppler-utils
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
            "--oidc-issuer"
            "https://id.${config.domains.main}/oauth2/openid/print-scan-web"
            "--oidc-group"
            cfg.kanidmGroup
          ]
          ++ lib.concatMap (host: [
            "--oidc-host"
            host
          ]) (cfg.hostNames ++ meshHosts)
          ++ lib.optionals config.services.printByMail.enable [
            "--mail-address"
            config.services.printByMail.address
          ]
          ++ lib.optionals (cfg.powerSwitch != null) [
            "--ha-url"
            "http://${toString config.networking.homeLan.homeAssistant}:8123"
            "--ha-token-file"
            config.sops.secrets."print-scan-web/ha-token".path
            "--power-switch"
            cfg.powerSwitch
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

    # Set by nginx from the client address, never passed on from the client.
    services.nginx.appendHttpConfig = ''
      geo $print_scan_anonymous {
        default "";
        ${lib.concatMapStrings (net: "${net} 1;\n") cfg.anonymousFrom}
      }
    '';

    services.nginx.virtualHosts.${builtins.head cfg.hostNames} = {
      serverAliases = builtins.tail cfg.hostNames ++ meshHosts;
      enableACME = true;
      forceSSL = true;
      extraConfig = ''
        ${lib.concatMapStrings (net: "allow ${net};\n") cfg.allowFrom}
        deny all;
      '';
      locations = {
        "/" = {
          proxyPass = "http://127.0.0.1:${toString cfg.port}";
          recommendedProxySettings = true;
          extraConfig = ''
            proxy_set_header X-Office-Anonymous $print_scan_anonymous;
            client_max_body_size 60m;
            proxy_request_buffering on;
            # ?wait=1 scans wait for the socket, the scanner and OCR.
            proxy_read_timeout 900s;
            gzip on;
            gzip_types text/html application/json;
          '';
        };
      };
    };
  };
}
