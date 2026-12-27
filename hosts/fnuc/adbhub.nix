# ADB device hub on fnuc: owns adb-server, exposes devices over TCP proxies
# (`adb connect fnuc:<port>`), serves the WebCodecs scrcpy / PWA remote-app UI
# on adb.fnuc.<mesh domain> and adb.<main domain> (through the load
# balancer) behind native Kanidm sign-in, and integrates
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
  # Device pictures: the device types' front and rear renders from NetBox
  # (the right colour variants), composed and inlined as WebP data URLs.
  img = name: "data:image/webp;base64,${builtins.readFile ./adbhub-images/${name}.webp.b64}";
  adbhubPkg = inputs.adbhub.packages.${pkgs.stdenv.hostPlatform.system}.adbhub;

  # adb.fnuc.<mesh domain> on every mesh network; the public
  # adb.<main domain> comes in through the load-balancer backends
  # (services/http/adbhub.nix), which pass it on over the mesh.
  meshHosts = config.domains.meshHosts "adb";
  publicHost = "adb.${config.domains.main}";
  allHosts = meshHosts ++ [ publicHost ];
  primaryHost = builtins.head meshHosts;
  serverAliases = builtins.tail allHosts;
in
{
  imports = [ inputs.adbhub.nixosModules.default ];

  environment.systemPackages = [ adbhubPkg ];

  # Same value as the adbhub client's secret on the Kanidm primary (rofl-10).
  sops.secrets = {
    "adbhub/oidc-client-secret" = config.sops.mkHostSecret {
      owner = config.services.adbhub.user;
      restartUnits = [ "adbhub.service" ];
    };
    # Same value on every cluster node (services/adbhub-node.nix).
    "adbhub/cluster-psk" = config.sops.mkHostSecret { restartUnits = [ "adbhub.service" ]; };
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

      # In the links that join a phone (QR code), also when made on a mesh name.
      publicUrl = "https://${publicHost}";

      # Cluster hub: nodes (laptops with phones on USB) dial in over the mesh
      # only (NetBird first, Tailscale as fallback) and authenticate with the
      # pre-shared key; their devices show up here "via <node>".
      cluster = {
        listen = [ "0.0.0.0" ];
        nodes = [
          "ge2"
          "gk4"
        ];
        openFirewallInterfaces = [
          config.services.netbird.clients.netbird-io.interface
          "tailscale0"
        ];
        pskFile = config.sops.secrets."adbhub/cluster-psk".path;
      };

      devices = {
        # Zenfone 10 (on whichever cluster host it is plugged into)
        zf10 = {
          match = "ASUS_AI2302";
          label = "Zenfone 10";
          imageUrl = img "zenfone-10";
          # Streams on the Screen tab without pressing Start.
          autoStream = true;
          # Pinned: node relay ports follow the sorted device IDs, and "wd3"
          # sorts before "zf10".
          relayPort = 55558;
          proxy = {
            port = 15555;
            # Loopback only: NetBird/Tailscale are trusted interfaces here, so a
            # 0.0.0.0 proxy gave every mesh host unauthenticated adb. Remote use
            # goes through the authenticated cluster (adbhub connect/scrcpy).
            address = "127.0.0.1";
          };
          # Wi-Fi ADB while USB is down (USB wins otherwise). It also lets
          # adbhub's USB self-heal reach the phone. The port opens once the
          # phone was unlocked and rooted after a boot (hosts/zf10/home.nix).
          connect = [ "zf10.lan:5555" ];
        };
        # Mi Pad 4 (Wi-Fi ADB from fnuc while USB is down; USB wins otherwise)
        mp4 = {
          match = "clover";
          label = "Mi Pad 4";
          imageUrl = img "mi-pad-4";
          # Streams on the Screen tab without pressing Start.
          autoStream = true;
          proxy = {
            port = 15556;
            # Loopback only: NetBird/Tailscale are trusted interfaces here, so a
            # 0.0.0.0 proxy gave every mesh host unauthenticated adb. Remote use
            # goes through the authenticated cluster (adbhub connect/scrcpy).
            address = "127.0.0.1";
          };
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
          imageUrl = img "pixel-11-pro";
          # Ask before a stream starts and never unlock it automatically.
          confirm = {
            connect = true;
            unlock = true;
          };
          proxy = {
            port = 15557;
            # Loopback only: NetBird/Tailscale are trusted interfaces here, so a
            # 0.0.0.0 proxy gave every mesh host unauthenticated adb. Remote use
            # goes through the authenticated cluster (adbhub connect/scrcpy).
            address = "127.0.0.1";
          };
          commands.connect = {
            label = "Connect p11";
            exec = "zsh -lc 'zhj adb::connect p11'";
            autoOnOfflineSelect = true;
          };
        };
        # Pixel 5: on USB, or over Wi-Fi ADB (reconnected by adbhub, so a
        # restart of adbhub and its adb server does not lose it).
        px5 = {
          match = "redfin";
          label = "Pixel 5";
          imageUrl = img "pixel-5";
          proxy = {
            port = 15558;
            # Loopback only: NetBird/Tailscale are trusted interfaces here, so a
            # 0.0.0.0 proxy gave every mesh host unauthenticated adb. Remote use
            # goes through the authenticated cluster (adbhub connect/scrcpy).
            address = "127.0.0.1";
          };
          connect = [ "px5.lan:5555" ];
        };
        # Google TV Streamer (4K): Wi-Fi ADB only. Starting a stream or
        # unlocking turns the TV on, so both ask first (and nodes do not
        # auto-connect it).
        wd3 = {
          match = "kirkwood";
          label = "Wolfgang der III";
          imageUrl = img "tv-streamer-4k";
          relayPort = 55559;
          confirm = {
            connect = true;
            unlock = true;
          };
          connect = [ "wolfgang-der-iii.lan:5555" ];
        };
        # Android emulators (modules/android-emulator). Their hosts open the
        # tunnel themselves and are no cluster nodes: see adb-tunnel.nix there.
        rofl-droid-01 = {
          # By serial: the emulators all report the same model.
          match = "127.0.0.1:15567";
          label = "rofl-droid-01";
          # Pinned: it sorts before zf10 and must not take its port.
          relayPort = 55560;
          # Loopback only, like the phones; `adbhub shell` on fnuc needs it.
          proxy = {
            port = 15560;
            address = "127.0.0.1";
          };
          usbSelfHeal = false;
          connect = [ "127.0.0.1:15567" ];
          reverseTunnel.port = 15567;
        };
        rofl-droid-02 = {
          match = "127.0.0.1:15568";
          label = "rofl-droid-02";
          relayPort = 55561;
          proxy = {
            port = 15561;
            address = "127.0.0.1";
          };
          usbSelfHeal = false;
          connect = [ "127.0.0.1:15568" ];
          reverseTunnel.port = 15568;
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
