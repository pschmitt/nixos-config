# Expose locally attached ADB devices on TCP ports of this host, so other
# machines can `adb connect HOST:PORT` to a phone plugged into (or reachable
# from) this one.
#
# services.adb-proxy.devices.<name> picks a device the way the adb:: zsh
# helpers do (`adb::shell -d MATCH`): a case-insensitive substring of its
# serial, model, product or device name. When the device shows up over more
# than one transport, USB wins.
#
# Two modes:
# - direct: the proxy answers clients as the device's adbd would and relays
#   every stream through the local adb server. The device needs no
#   adb-over-TCP. With `authorizedKeysFile`, only those client keys may
#   connect; otherwise the network (firewall) is the only gate.
# - tcp: `adb forward` to the device's own adbd TCP port (adb tcpip), with
#   socat in front. The device itself authorizes each client key;
#   `ensureTcpip` turns adbd's TCP port on when it is off.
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

  directProxy = pkgs.writers.writePython3Bin "adb-proxy-direct" {
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ./scripts/adb-proxy-direct.py);

  tcpProxy = pkgs.writeShellApplication {
    name = "adb-proxy-tcp";
    runtimeInputs = [
      cfg.package
      pkgs.coreutils
      pkgs.gawk
      pkgs.socat
    ];
    text = builtins.readFile ./scripts/adb-proxy-tcp.sh;
  };

  deviceModule =
    { name, config, ... }:
    {
      options = {
        enable = lib.mkEnableOption "the ADB proxy for this device" // {
          default = true;
        };

        mode = mkOption {
          type = types.enum [
            "direct"
            "tcp"
          ];
          default = "direct";
          description = ''
            `direct`: relay the ADB protocol through the local adb server; the
            device needs no adb-over-TCP. `tcp`: forward to the device's own
            adbd TCP port (`adb tcpip`), so the device authorizes clients.
          '';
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

        connect = mkOption {
          type = types.coercedTo types.str lib.singleton (types.listOf types.str);
          default = [ ];
          example = [
            "phone.lan:5555"
            "127.0.0.1:15566"
          ];
          description = ''
            `direct` mode: `adb connect` targets for a device on Wi-Fi ADB
            (a single string works too). Whenever no device matches, e.g.
            after the adb server restarted, the proxy tries them in order
            until one yields the device. Put a fallback route last, such as
            a reverse SSH tunnel to the device's adbd on this host's
            loopback.
          '';
        };

        reverseTunnel = {
          port = mkOption {
            type = types.nullOr types.port;
            default = null;
            example = 15566;
            description = ''
              Accept a reverse SSH tunnel from the device on this loopback
              port (`ssh -R 127.0.0.1:PORT:127.0.0.1:5555` from the device),
              a fallback route to its adbd (`adb tcpip`) when USB and direct
              Wi-Fi ADB fail. Add `127.0.0.1:PORT` to `connect`. The
              restricted account `adb-tunnel-NAME` may do nothing but open
              that one forwarding.
            '';
          };

          authorizedKeys = mkOption {
            type = types.listOf types.str;
            default = [ ];
            description = ''
              Public keys of the device allowed to open the tunnel. Keep
              them in the private configuration.
            '';
          };
        };

        preferUsb = mkOption {
          type = types.bool;
          default = true;
          description = "Prefer a USB transport when the device is connected more than once.";
        };

        devicePort = mkOption {
          type = types.port;
          default = 5555;
          description = "`tcp` mode: TCP port of adbd on the device.";
        };

        localPort = mkOption {
          type = types.port;
          default = config.port + 20000;
          defaultText = lib.literalExpression "port + 20000";
          description = "`tcp` mode: loopback port of the `adb forward` to the device.";
        };

        ensureTcpip = mkOption {
          type = types.bool;
          default = true;
          description = ''
            `tcp` mode: run `adb tcpip devicePort` when adbd does not listen on
            TCP yet (for example after a reboot). This restarts adbd on the
            device.
          '';
        };
      };
    };

  enabledDevices = filterAttrs (_: d: d.enable) cfg.devices;
  tunnelDevices = filterAttrs (_: d: d.reverseTunnel.port != null) enabledDevices;
  tunnelUser = name: "adb-tunnel-${name}";

  listenSpecs =
    d:
    (lib.optional (d.address != null) "${d.address}:${toString d.port}")
    ++ map (iface: "%${iface}:${toString d.port}") d.interfaces;

  deviceEnvironment =
    d:
    {
      MATCH = d.match;
      LISTEN = concatStringsSep " " (listenSpecs d);
      PREFER_USB = if d.preferUsb then "1" else "0";
    }
    // (
      if d.mode == "direct" then
        lib.optionalAttrs (cfg.authorizedKeysFile != null) {
          AUTHORIZED_KEYS_FILE = cfg.authorizedKeysFile;
        }
        // lib.optionalAttrs (d.connect != [ ]) {
          CONNECT = concatStringsSep " " d.connect;
          CONNECT_INTERVAL = toString cfg.connectInterval;
        }
      else
        {
          LOCAL_PORT = toString d.localPort;
          DEVICE_PORT = toString d.devicePort;
          ENSURE_TCPIP = if d.ensureTcpip then "1" else "0";
          INTERVAL = toString cfg.interval;
        }
    );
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

    authorizedKeysFile = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "/home/user/.android/adb_keys";
      description = ''
        `direct` mode: file with the adb public keys (`~/.android/adbkey.pub`
        lines of the clients) allowed to connect. A runtime path, read on
        every connection. Without it, every client that reaches a port is
        accepted.
      '';
    };

    connectInterval = mkOption {
      type = types.ints.positive;
      default = 300;
      description = ''
        `direct` mode: seconds between background checks that reconnect a
        lost `connect` device. A client that finds no device triggers a
        reconnect right away.
      '';
    };

    interval = mkOption {
      type = types.ints.positive;
      default = 5;
      description = "`tcp` mode: seconds between device checks.";
    };

    devices = mkOption {
      type = types.attrsOf (types.submodule deviceModule);
      default = { };
      example = lib.literalExpression ''
        {
          zf10 = { match = "ASUS_AI2302"; port = 15555; };
          mp4 = { match = "clover"; port = 15556; mode = "tcp"; interfaces = [ "tailscale0" ]; };
        }
      '';
      description = "Devices to expose, keyed by a name used for the systemd unit.";
    };
  };

  config = mkIf cfg.enable (mkMerge [
    {
      assertions =
        let
          ports = lib.concatMap (d: [ d.port ] ++ lib.optional (d.mode == "tcp") d.localPort) (
            lib.attrValues enabledDevices
          );
        in
        [
          {
            assertion = lib.length ports == lib.length (lib.unique ports);
            message = "services.adb-proxy.devices: port and localPort must be unique across all devices.";
          }
        ];

      systemd.services = {
        # One adb server for this host. Interactive adb commands of the user
        # reuse it; a stray fork-server started by a client is replaced.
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
          description = "ADB proxy for ${name} (${d.mode}, port ${toString d.port})";
          wantedBy = [ "multi-user.target" ];
          requires = [ "adb-server.service" ];
          after = [
            "adb-server.service"
            "network-online.target"
          ];
          wants = [ "network-online.target" ];
          environment = deviceEnvironment d;
          serviceConfig = {
            User = cfg.user;
            ExecStart = lib.getExe (if d.mode == "direct" then directProxy else tcpProxy);
            Restart = "always";
            RestartSec = 5;
            # SO_BINDTODEVICE for the interface listeners
            AmbientCapabilities = lib.optional (d.interfaces != [ ]) "CAP_NET_RAW";
          };
        }
      ) enabledDevices;
    }

    (mkIf (tunnelDevices != { }) {
      users.groups = mapAttrs' (name: _: nameValuePair (tunnelUser name) { }) tunnelDevices;
      users.users = mapAttrs' (
        name: d:
        nameValuePair (tunnelUser name) {
          isSystemUser = true;
          group = tunnelUser name;
          home = "/var/empty";
          shell = "${pkgs.shadow}/bin/nologin";
          # No shell, no command, no local forwarding: only the one loopback
          # listener of the device's reverse tunnel.
          openssh.authorizedKeys.keys = map (
            key:
            ''restrict,port-forwarding,permitlisten="127.0.0.1:${toString d.reverseTunnel.port}",command="${pkgs.coreutils}/bin/false" ''
            + key
          ) d.reverseTunnel.authorizedKeys;
        }
      ) tunnelDevices;

      services.openssh.extraConfig = lib.mkAfter (
        lib.concatMapStrings (name: ''
          Match User ${tunnelUser name}
            AuthenticationMethods publickey
            PasswordAuthentication no
            KbdInteractiveAuthentication no
            AllowTcpForwarding remote
            GatewayPorts no
            AllowStreamLocalForwarding no
            AllowAgentForwarding no
            X11Forwarding no
            PermitTunnel no
            PermitTTY no
            PermitUserRC no
        '') (lib.attrNames tunnelDevices)
      );
    })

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
