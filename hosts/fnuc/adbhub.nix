# ADB device hub on fnuc: owns adb-server, exposes devices over TCP proxies
# (`adb connect fnuc:<port>`), serves the WebCodecs scrcpy / PWA remote-app UI
# on adb.fnuc.<mesh domain> behind native Kanidm sign-in, and integrates
# declaroid.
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

  # Same value as the adbhub client's secret on the Kanidm primary (rofl-10).
  sops.secrets."adbhub/oidc-client-secret" = config.sops.mkHostSecret {
    owner = config.services.adbhub.user;
    restartUnits = [ "adbhub.service" ];
  };

  services = {
    adbhub = {
      enable = true;
      package = adbhubPkg;
      user = config.mainUser.username;
      listen = "127.0.0.1:${toString adbhubPort}";
      connectInterval = 30;
      declaroidBin = lib.getExe inputs.declaroid.packages.${pkgs.stdenv.hostPlatform.system}.default;
      extraPackages = [ pkgs.zsh ];

      # Native Kanidm sign-in (client `adbhub`, group adbhub-users); the
      # local CLI uses the API token in /run/adbhub/api-token.
      oidc = {
        enable = true;
        issuerUrl = "https://id.${config.domains.main}/oauth2/openid/adbhub";
        clientId = "adbhub";
        clientSecretFile = config.sops.secrets."adbhub/oidc-client-secret".path;
        allowedGroups = [ "adbhub-users" ];
        allowedHosts = allHosts;
      };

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
          # The black model (GSMArena's product shot is the gold one): the
          # front view cropped from its photo gallery, inlined as a data URL.
          imageUrl = "data:image/jpeg;base64,${builtins.readFile ./adbhub-images/mi-pad-4-black.jpg.b64}";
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
          # The black model (GSMArena's product shot is the green one): its
          # back and front from GSMArena's gallery, inlined as a data URL.
          imageUrl = "data:image/jpeg;base64,${builtins.readFile ./adbhub-images/pixel-5-black.jpg.b64}";
          proxy.port = 15558;
        };
      };
    };

    nginx.virtualHosts."${primaryHost}" = {
      inherit serverAliases;
      enableACME = true;
      forceSSL = true;
      # adbhub signs users in itself (Kanidm OIDC, services.adbhub.oidc).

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
