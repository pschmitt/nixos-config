# Update server for a Lenovo Smart Clock running TECHO5: serves the image from
# pkgs/techo5-sparrow, so Home Assistant offers new versions as updates.
#
# The clock's daemon has the server's address and public key built in and only
# believes a manifest signed with the matching private key, so plain http on
# the home LAN is enough. A clock on an upstream build does not know the server
# and needs the image once by hand (docs/techo5.md).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.services.techo5-updates;
  path = "/fetch/firmware/arm-sparrow";
  stateDir = "/var/lib/techo5-updates";

  sign = pkgs.writeShellApplication {
    name = "techo5-updates-sign";
    runtimeInputs = [ pkgs.openssl ];
    text = builtins.readFile ./scripts/techo5-updates-sign.sh;
  };
in
{
  options.services.techo5-updates = {
    enable = lib.mkEnableOption "the TECHO5 update server for the Lenovo Smart Clock";

    hostName = mkOption {
      type = types.str;
      example = "techo5.example.lan";
      description = "Name the clock reaches this server by. Built into its image.";
    };

    publicKey = mkOption {
      type = types.str;
      description = "Raw ed25519 public key in base64. Built into the clock's image.";
    };

    signingKeyFile = mkOption {
      type = types.path;
      description = "File with the ed25519 private key (PEM) that signs the manifest.";
    };

    allowFrom = mkOption {
      type = types.listOf types.str;
      description = "Networks that may fetch updates.";
    };

    package = mkOption {
      type = types.package;
      readOnly = true;
      default = pkgs.techo5-sparrow.override {
        updateUrl = "http://${cfg.hostName}";
        updateKey = cfg.publicKey;
      };
      defaultText = lib.literalMD "`pkgs.techo5-sparrow` built for this server";
      description = "The served image.";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.techo5-updates-sign = {
      description = "Sign the TECHO5 update manifest";
      wantedBy = [ "multi-user.target" ];
      before = [ "nginx.service" ];
      environment.PUBLIC_KEY = cfg.publicKey;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${lib.getExe sign} ${cfg.package}/manifest.json ${stateDir}/manifest.json.sig";
        LoadCredential = "signing-key:${cfg.signingKeyFile}";
        StateDirectory = "techo5-updates";
        PrivateNetwork = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
      };
    };

    services.nginx.virtualHosts.${cfg.hostName} = {
      extraConfig = ''
        ${lib.concatMapStrings (net: "allow ${net};\n") cfg.allowFrom}
        deny all;
      '';
      locations = {
        "/".return = "404";
        "${path}/".alias = "${cfg.package}/";
        "= ${path}/manifest.json.sig".alias = "${stateDir}/manifest.json.sig";
      };
    };
  };
}
