# ADB device hub on fnuc: owns adb-server, exposes devices over TCP proxies
# (`adb connect fnuc:<port>`), serves the WebCodecs scrcpy / PWA remote-app UI
# on adb.fnuc.<mesh domain>, and integrates declaroid.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  adbhubPort = 8080;
  adbhubPkg = inputs.adbhub.packages.${pkgs.stdenv.hostPlatform.system}.adbhub;

  # adb.fnuc.<mesh domain> on every mesh network
  allHosts = config.domains.meshHosts "adb";
  primaryHost = builtins.head allHosts;
  serverAliases = builtins.tail allHosts;
in
{
  imports = [ inputs.adbhub.nixosModules.default ];

  environment.systemPackages = [ adbhubPkg ];

  # Let custom commands (e.g. rbw) reach the user's running agent socket.
  systemd.services.adbhub.environment.XDG_RUNTIME_DIR = "/run/user/${
    toString config.users.users.${config.mainUser.username}.uid
  }";

  services = {
    adbhub = {
      enable = true;
      package = adbhubPkg;
      user = config.mainUser.username;
      listen = "127.0.0.1:${toString adbhubPort}";
      connectInterval = 30;
      declaroidBin = lib.getExe inputs.declaroid.packages.${pkgs.stdenv.hostPlatform.system}.default;
      extraPackages = [ pkgs.zsh ];

      devices = {
        # Zenfone 10
        zf10 = {
          match = "ASUS_AI2302";
          label = "Zenfone 10";
          imageUrl = "https://fdn2.gsmarena.com/vv/bigpic/asus-zenfone10.jpg";
          proxy.port = 15555;
        };
        # Mi Pad 4 (Wi-Fi ADB from fnuc while USB is down; USB wins otherwise)
        mp4 = {
          match = "clover";
          label = "Mi Pad 4";
          imageUrl = "https://fdn2.gsmarena.com/vv/bigpic/xiaomi-mi-pad-4.jpg";
          proxy.port = 15556;
          connect = [
            "mi-pad-4.lan:5555"
            "127.0.0.1:15566"
          ];
          reverseTunnel.port = 15566;
        };
        # Pixel 11 Pro: proxied while on USB or after a manual/auto `adb::connect p11`.
        p11 = {
          match = "grizzly";
          label = "Pixel 11 Pro";
          imageUrl = "https://fdn2.gsmarena.com/vv/bigpic/google-pixel-11-pro.jpg";
          proxy.port = 15557;
          commands.connect = {
            label = "Connect p11";
            exec = "zsh -lc 'zhj adb::connect p11'";
            autoOnOfflineSelect = true;
          };
        };
        # Pixel 5: proxied while on USB or after a manual `adb connect`.
        px5 = {
          match = "redfin";
          label = "Pixel 5";
          imageUrl = "https://fdn2.gsmarena.com/vv/bigpic/google-pixel-5-5g.jpg";
          proxy.port = 15558;
        };
      };
    };

    nginx.virtualHosts."${primaryHost}" = {
      inherit serverAliases;
      enableACME = true;
      forceSSL = true;
      # The SSO gate is bypassed for requests that come in over the mesh
      sso = {
        enable = true;
        haIngressBypass = false;
      };

      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString adbhubPort}";
        proxyWebsockets = true;
        recommendedProxySettings = true;
        extraConfig = ''
          # Scrcpy video/control streams and declaroid SSE are long-lived
          proxy_read_timeout 1h;
          proxy_send_timeout 1h;
          proxy_buffering off;
        '';
      };
    };

    monit.checks.adbhub = {
      type = "host";
      address = "127.0.0.1";
      group = "services";
      restartUnit = "adbhub.service";
      conditions = ''
          with timeout 180 seconds
        if failed
          port ${toString adbhubPort}
          protocol http
          request "/api/health"
          with timeout 30 seconds
          for 3 cycles
        then restart
        if 3 restarts within 15 cycles then alert
      '';
    };
  };
}
