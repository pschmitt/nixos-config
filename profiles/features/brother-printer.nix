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
  printerUri = "ipp://printer.lan:631";
  viaServer = cfg.server != null;

  autopower = pkgs.writeShellApplication {
    name = "autopower";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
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

  # The Brother PPD for a host that prints through the server: same options
  # (duplex, ...) in the dialogs, but no Brother filter. The job goes to the
  # server as PDF with its options, and the server's Brother driver renders
  # it. With the filter, the rendered job went out labelled as PDF (its
  # *cupsFilter line names application/vnd.cups-pdf), and the server ran the
  # Brother filter on it a second time: nothing came out.
  viaServerPpd = pkgs.runCommand "brother-hll2340d-via-server-ppd" { } ''
    mkdir -p "$out/share/cups/model"
    sed -e '/^\*cupsFilter:/d' \
      -e 's/^\*PCFileName: .*/*PCFileName: "HLL2340DS.PPD"\n*cupsFilter: "application\/vnd.cups-pdf 0 -"/' \
      -e 's/^\*NickName: .*/*NickName: "Brother HL-L2340D via print server"/' \
      ${pkgs.cups-brother-hll2340dw}/share/cups/model/brother-HLL2340D-cups-en.ppd \
      > "$out/share/cups/model/brother-HLL2340D-via-server.ppd"
    grep -q '^\*cupsFilter: "application/vnd.cups-pdf 0 -"' "$out/share/cups/model/brother-HLL2340D-via-server.ppd"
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
        printer on). The print dialogs here show the Brother options (duplex,
        ...); the job goes there as PDF with them, and that host's driver
        renders it. null: print to the printer directly.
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
        drivers = [
          pkgs.cups-brother-hll2340dw
        ]
        ++ lib.optional cfg.autoPower.enable autopowerBackend
        ++ lib.optional viaServer viaServerPpd;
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
              model = if viaServer then "brother-HLL2340D-via-server.ppd" else "brother-HLL2340D-cups-en.ppd";
              ppdOptions = {
                PageSize = "A4";
                MediaType = "PLAIN";
                InputSlot = "TRAY1";
                # Both sides by default (long edge); one side is a choice per job.
                Duplex = "DuplexNoTumble";
                Resolution = "600dpi";
                TonerSaveMode = "OFF";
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
