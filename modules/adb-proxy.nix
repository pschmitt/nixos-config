# Expose locally attached ADB devices on TCP ports of this host, so other
# machines can `adb connect HOST:PORT` to a phone plugged into (or reachable
# from) this one.
#
# services.adb-proxy.devices.<name> picks a device the way the adb:: zsh
# helpers do (`adb::shell -d MATCH`): a case-insensitive substring of its
# serial, model, product or device name. When the device shows up over more
# than one transport, USB wins. The device's adbd must listen on TCP (adb
# tcpip); `ensureTcpip` turns that on when it does not. adbd still asks every
# new client key for authorization on the device.
#
# All proxies share one adb server, run as the main user by adb-server.service
# (the user's interactive adb commands talk to the same server).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    concatMap
    concatStringsSep
    filterAttrs
    mapAttrs'
    mkEnableOption
    mkIf
    mkMerge
    mkOption
    nameValuePair
    types
    ;

  cfg = config.services.adb-proxy;
  adb = lib.getExe' cfg.package "adb";

  proxyScript = pkgs.writeShellApplication {
    name = "adb-proxy";
    runtimeInputs = [
      cfg.package
      pkgs.coreutils
      pkgs.gawk
      pkgs.socat
    ];
    text = builtins.readFile ./scripts/adb-proxy.sh;
  };

  deviceModule =
    { name, config, ... }:
    {
      options = {
        enable = lib.mkEnableOption "the ADB proxy for this device" // {
          default = true;
        };

        match = mkOption {
          type = types.str;
          default = name;
          example = "ASUS_AI2302";
          description = ''
            Case-insensitive substring of the device's serial, model, product
            or device name (as reported by `adb devices -l`). Prefer the
            model or device name: serials are identifying.
          '';
        };

        port = mkOption {
          type = types.port;
          example = 15555;
          description = "Port that clients `adb connect` to.";
        };

        address = mkOption {
          type = types.nullOr types.str;
          default = if config.interfaces == [ ] then "0.0.0.0" else null;
          defaultText = lib.literalExpression ''if interfaces == [ ] then "0.0.0.0" else null'';
          example = "127.0.0.1";
          description = ''
            Address to listen on (IPv4 or IPv6). Combined with `interfaces`
            when both are set.
          '';
        };

        interfaces = mkOption {
          type = types.listOf types.str;
          default = [ ];
          example = [
            "nb-brkn"
            "tailscale0"
          ];
          description = ''
            Network interfaces to listen on (SO_BINDTODEVICE, IPv4 and IPv6).
          '';
        };

        openFirewall = mkOption {
          type = types.bool;
          default = false;
          description = ''
            Open `port` in the firewall: on `interfaces` when set, globally
            otherwise. Interfaces that are already trusted need nothing.
          '';
        };

        devicePort = mkOption {
          type = types.port;
          default = 5555;
          description = "TCP port of adbd on the device.";
        };

        localPort = mkOption {
          type = types.port;
          default = config.port + 20000;
          defaultText = lib.literalExpression "port + 20000";
          description = "Loopback port of the `adb forward` to the device.";
        };

        preferUsb = mkOption {
          type = types.bool;
          default = true;
          description = "Prefer a USB transport when the device is connected more than once.";
        };

        ensureTcpip = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Run `adb tcpip devicePort` when adbd does not listen on TCP yet
            (for example after a reboot). This restarts adbd on the device.
          '';
        };
      };
    };

  enabledDevices = filterAttrs (_: d: d.enable) cfg.devices;

  listenSpecs =
    d:
    (lib.optional (d.address != null) "${d.address}:${toString d.port}")
    ++ map (iface: "%${iface}:${toString d.port}") d.interfaces;
in
{
  options.services.adb-proxy = {
    enable = mkEnableOption "TCP proxies for locally attached ADB devices";

    package = lib.mkPackageOption pkgs "android-tools" { };

    user = mkOption {
      type = types.str;
      default = config.mainUser.username;
      defaultText = lib.literalExpression "config.mainUser.username";
      description = ''
        User that runs the adb server and the proxies. Its ~/.android/adbkey
        is the key the devices must have authorized, and it needs access to
        the USB devices.
      '';
    };

    interval = mkOption {
      type = types.ints.positive;
      default = 5;
      description = "Seconds between device checks.";
    };

    devices = mkOption {
      type = types.attrsOf (types.submodule deviceModule);
      default = { };
      example = lib.literalExpression ''
        {
          zf10 = { match = "ASUS_AI2302"; port = 15555; };
          mp4 = { match = "clover"; port = 15556; interfaces = [ "tailscale0" ]; };
        }
      '';
      description = "Devices to expose, keyed by a name used for the systemd unit.";
    };
  };

  config = mkIf cfg.enable (mkMerge [
    {
      assertions =
        let
          ports = concatMap (d: [
            d.port
            d.localPort
          ]) (lib.attrValues enabledDevices);
        in
        [
          {
            assertion = lib.length ports == lib.length (lib.unique ports);
            message = "services.adb-proxy.devices: port and localPort must be unique across all devices.";
          }
        ];

      # One adb server for this host. Interactive adb commands of the user
      # reuse it; a stray fork-server started by a client is replaced.
      systemd.services = {
        adb-server = {
          description = "ADB server";
          wantedBy = [ "multi-user.target" ];
          after = [ "network.target" ];
          serviceConfig = {
            User = cfg.user;
            ExecStartPre = "-${adb} kill-server";
            ExecStart = "${adb} -L tcp:5037 nodaemon server";
            Restart = "always";
            RestartSec = 2;
          };
        };
      }
      // mapAttrs' (
        name: d:
        nameValuePair "adb-proxy-${name}" {
          description = "ADB proxy for ${name} (port ${toString d.port})";
          wantedBy = [ "multi-user.target" ];
          requires = [ "adb-server.service" ];
          after = [
            "adb-server.service"
            "network-online.target"
          ];
          wants = [ "network-online.target" ];
          environment = {
            MATCH = d.match;
            LOCAL_PORT = toString d.localPort;
            DEVICE_PORT = toString d.devicePort;
            LISTEN = concatStringsSep " " (listenSpecs d);
            PREFER_USB = if d.preferUsb then "1" else "0";
            ENSURE_TCPIP = if d.ensureTcpip then "1" else "0";
            INTERVAL = toString cfg.interval;
          };
          serviceConfig = {
            User = cfg.user;
            ExecStart = lib.getExe proxyScript;
            Restart = "always";
            RestartSec = 5;
          };
        }
      ) enabledDevices;
    }

    {
      networking.firewall = mkMerge (
        lib.mapAttrsToList (
          _: d:
          mkIf d.openFirewall (
            if d.interfaces == [ ] then
              { allowedTCPPorts = [ d.port ]; }
            else
              {
                interfaces = lib.genAttrs d.interfaces (_: {
                  allowedTCPPorts = [ d.port ];
                });
              }
          )
        ) enabledDevices
      );
    }
  ]);
}
