{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.nix-proprietary-sources;
  # `requireFile` sources cannot be fetched by Nix; the store path each one
  # must have is known at evaluation time.
  sourcePath =
    pkg: builtins.unsafeDiscardStringContext (pkgs.requireFile pkg.proprietarySource).outPath;
  sourceManifest = (pkgs.formats.json { }).generate "proprietary-sources.json" (
    map (pkg: {
      inherit (pkg.proprietarySource) name url;
      # Plain text: with its context, writing the JSON would try to build
      # the requireFile derivation, which is exactly what fails without it.
      path = sourcePath pkg;
    }) cfg.packages
  );
  publish = cfg.niks3 != null;
  pinManifest = (pkgs.formats.json { }).generate "proprietary-source-pins.json" (
    lib.mapAttrs (_: sourcePath) cfg.niks3.pins
  );
  seed = pkgs.writeShellApplication {
    name = "nix-proprietary-sources";
    runtimeInputs = [
      config.nix.package
      pkgs.curl
      pkgs.jq
    ]
    ++ lib.optional publish pkgs.niks3;
    text = builtins.readFile ./scripts/nix-proprietary-sources.sh;
  };
in
{
  options.services.nix-proprietary-sources = {
    enable = lib.mkEnableOption "seeding the store with the sources of proprietary packages";
    packages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      description = "Packages whose `proprietarySource` (a `requireFile` source) is kept in the store.";
    };
    netrcFile = lib.mkOption {
      type = lib.types.str;
      description = "Runtime path of a netrc file with credentials for the source URLs.";
    };
    niks3 = lib.mkOption {
      default = null;
      description = "Optional publication of selected sources to a private Niks3 cache.";
      type = lib.types.nullOr (
        lib.types.submodule {
          options = {
            serverUrl = lib.mkOption {
              type = lib.types.str;
              description = "Private Niks3 publication endpoint.";
            };
            tokenFile = lib.mkOption {
              type = lib.types.str;
              description = "Runtime path to the Niks3 publication token.";
            };
            pins = lib.mkOption {
              type = lib.types.attrsOf lib.types.package;
              description = "Stable Niks3 pin names mapped to packages from the source list.";
            };
          };
        }
      );
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = lib.optional publish {
      assertion = lib.all (pkg: lib.elem (sourcePath pkg) (map sourcePath cfg.packages)) (
        lib.attrValues cfg.niks3.pins
      );
      message = "Each proprietary source published to Niks3 must be configured for seeding.";
    };
    systemd = {
      services.nix-proprietary-sources = {
        description = "Add proprietary package sources to the Nix store";
        # Also on activation, so new or changed sources are seeded right away.
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        environment = {
          NIX_PROPRIETARY_NETRC = cfg.netrcFile;
        }
        // lib.optionalAttrs publish {
          NIKS3_SERVER_URL = cfg.niks3.serverUrl;
        };
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${lib.getExe seed} ${sourceManifest}${lib.optionalString publish " ${pinManifest}"}";
        }
        // lib.optionalAttrs publish {
          LoadCredential = [ "niks3-token:${cfg.niks3.tokenFile}" ];
        };
      };
      timers.nix-proprietary-sources = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "5m";
          OnCalendar = "daily";
          Persistent = true;
        };
      };
    };
  };
}
