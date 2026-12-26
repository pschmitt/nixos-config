# The home laser printer as the default CUPS queue, "bro".
#
# The printer hangs off a power socket that Home Assistant switches off when
# it is idle. One host (homePrinter.autoPower) switches it on for every job
# and shares its queue; the others (homePrinter.server) print through it.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.printing.homePrinter;
  printerUri = "ipp://printer.lan:631/ipp";
  viaServer = cfg.server != null;

  autopower = pkgs.writeShellApplication {
    name = "autopower";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.net-snmp
    ];
    text = ''
      AUTOPOWER_HA_URL=${lib.escapeShellArg "http://${toString config.networking.homeLan.homeAssistant}:8123"}
      AUTOPOWER_TOKEN_FILE=${lib.escapeShellArg config.sops.secrets."printer-autopower/ha-token".path}
      AUTOPOWER_SWITCH=${lib.escapeShellArg cfg.autoPower.switch}
      AUTOPOWER_IPP_BACKEND=${lib.escapeShellArg "${config.services.printing.package}/lib/cups/backend/ipp"}
      AUTOPOWER_WAIT=180
    ''
    + builtins.readFile ../../services/scripts/cups-autopower.sh;
  };

  # The printer's own driverless mode (IPP Everywhere: CUPS sends it
  # raster pages). The PPD is what `lpadmin -m everywhere` made from the
  # printer; it is stored here because that needs the printer switched on
  # when CUPS sets up the queue. Brother's driver (cups-brother-hll2340dw)
  # printed nothing at all for two-sided jobs.
  #
  # A host that prints through the server gets the same options (duplex,
  # ...) in its dialogs, but sends the job there as PDF with them, and the
  # server renders it.
  ppds = pkgs.runCommand "brother-hll2340d-ppds" { } ''
    mkdir -p "$out/share/cups/model"
    cp ${./brother-printer-everywhere.ppd} "$out/share/cups/model/brother-hll2340d-everywhere.ppd"
    sed -e '/^\*cupsFilter2:/d' \
      -e 's/^\*PCFileName: .*/*PCFileName: "ippevesv.ppd"\n*cupsFilter: "application\/vnd.cups-pdf 0 -"/' \
      -e 's/^\*NickName: .*/*NickName: "HL-L2340D series - via print server"/' \
      ${./brother-printer-everywhere.ppd} > "$out/share/cups/model/brother-hll2340d-via-server.ppd"
    grep -q '^\*cupsFilter: "application/vnd.cups-pdf 0 -"' "$out/share/cups/model/brother-hll2340d-via-server.ppd"
  '';

  # CUPS looks for backends in lib/cups/backend of its drivers.
  autopowerBackend = pkgs.runCommand "cups-autopower-backend" { } ''
    mkdir -p "$out/lib/cups/backend"
    ln -s ${lib.getExe autopower} "$out/lib/cups/backend/autopower"
  '';
in
{
  options.services.printing.homePrinter = {
    server = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "printserver.example.org";
      description = ''
        CUPS host whose bro queue prints for this one (and switches the
        printer on). The print dialogs here show the printer's options
        (duplex, ...); the job goes there as PDF with them, and that host
        renders it for the printer. null: print to the printer directly.
      '';
    };

    autoPower = {
      enable = lib.mkEnableOption "switching the printer's power socket on through Home Assistant for every job";
      switch = lib.mkOption {
        type = lib.types.str;
        default = "switch.ikea_printer_power_socket";
        description = "Home Assistant entity of the printer's power socket.";
      };
    };

    share = lib.mkEnableOption "sharing the bro queue (IPP Everywhere, announced over mDNS)";
  };

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = !(viaServer && (cfg.autoPower.enable || cfg.share));
          message = "services.printing.homePrinter: a host that prints through a server neither powers nor shares the printer.";
        }
        {
          assertion = !cfg.autoPower.enable || config.networking.homeLan.homeAssistant != null;
          message = "services.printing.homePrinter.autoPower needs networking.homeLan.homeAssistant.";
        }
      ];

      services.printing = {
        enable = true;
        drivers = [ ppds ] ++ lib.optional cfg.autoPower.enable autopowerBackend;
      };

      hardware.printers = {
        ensureDefaultPrinter = "bro";
        ensurePrinters = [
          (
            {
              name = "bro";
              description = "Brother HL-L2340DW";
              location = "home";
            }
            // {
              deviceUri =
                if viaServer then
                  "ipp://${cfg.server}:631/printers/bro"
                else if cfg.autoPower.enable then
                  "autopower:/${printerUri}"
                else
                  printerUri;
              model = if viaServer then "brother-hll2340d-via-server.ppd" else "brother-hll2340d-everywhere.ppd";
              ppdOptions = {
                PageSize = "A4";
                # Both sides by default (long edge); one side is a choice per job.
                Duplex = "DuplexNoTumble";
                # 600 dpi, as Brother's driver printed; Normal is 300.
                cupsPrintQuality = "High";
              }
              // lib.optionalAttrs cfg.share { printer-is-shared = "true"; };
            }
          )
        ];
      };
    }

    (lib.mkIf cfg.autoPower.enable {
      # The backend runs as cups:lp.
      sops.secrets."printer-autopower/ha-token" = {
        key = "home-assistant/token";
        group = "lp";
        mode = "0440";
      };
    })

    (lib.mkIf cfg.share {
      services.printing = {
        listenAddresses = [ "*:631" ];
        # Clients reach it by many names (LAN, NetBird, Tailscale): CUPS
        # rejects a Host: it does not know. Who may print is allowFrom's job.
        extraConf = ''
          ServerAlias *
        '';
        browsing = true;
        defaultShared = true;
      };
      # CUPS announces the queue through avahi.
      services.avahi = {
        enable = true;
        settings.publish = {
          disable-publishing = false;
          disable-user-service-publishing = false;
          publish-addresses = true;
        };
      };
    })
  ];
}
