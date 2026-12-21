# Stage the Stricknani importer in a separate NixOS container. Its browser is
# local to the container, with no membership in the authenticated browser mesh.
{ routing, browserMcp }:
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  name = "h-import";
  interface = "ve-${name}";
  # Private point-to-point link used only between the host and this container.
  hostAddress = "192.168.253.1";
  guestAddress = "192.168.253.2";
  apiPort = 8643;
  guestApiPort = 8642;
  modelPort = config.services.cli-proxy-api.settings.server.port;
  modelProxyPort = 8317;
  browserPort = 3001;
  nameservers = [
    "1.1.1.1"
    "9.9.9.9"
  ];
  secretDir = "/run/hermes-importer-secret";
  secretFile = "${secretDir}/env";
  secretMount = "/root/hermes-importer.env";
  package = config.services.hermes-agent.package;
  restrictedRouting = lib.recursiveUpdate routing {
    providers.cli-proxy-api.base_url = "http://${hostAddress}:${toString modelProxyPort}/v1";
    # The shared gateway's fallback login lives in its private auth.json.
    fallback_providers = [ ];
  };
  proxy = listen: target: {
    socket = {
      wantedBy = [ "sockets.target" ];
      socketConfig = {
        ListenStream = listen;
        FreeBind = true;
      };
    };
    service = {
      serviceConfig = {
        ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd ${target}";
        DynamicUser = true;
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
      };
    };
  };
  apiProxy = proxy "127.0.0.1:${toString apiPort}" "${guestAddress}:${toString guestApiPort}";
  modelProxy = pkgs.writers.writePython3Bin "hermes-importer-model-proxy" {
    libraries = [ pkgs.python3Packages.aiohttp ];
  } (builtins.readFile ./scripts/hermes-importer-model-proxy.py);
in
{
  # The host's root-only staging directory protects the bind-mounted file from
  # other host users. Inside the UID-mapped guest it is under /root, and the
  # Hermes module copies it to the agent's own protected home at activation.
  sops.secrets = {
    "hermes/apiServer/stricknaniKey".restartUnits = [
      "container@${name}.service"
      "hermes-importer-model.service"
    ];
    "cli-proxy-api/stricknani-client-key".restartUnits = [ "hermes-importer-model.service" ];
  };

  systemd = {
    sockets = {
      hermes-importer-api = apiProxy.socket;
      hermes-importer-model = {
        wantedBy = [ "sockets.target" ];
        socketConfig = {
          ListenStream = "${hostAddress}:${toString modelProxyPort}";
          FreeBind = true;
        };
      };
    };
    services = {
      "container@${name}" = {
        requires = [ "nftables.service" ];
        after = [ "nftables.service" ];
        preStart = lib.mkBefore ''
          (
            ${pkgs.coreutils}/bin/install -d -m 0700 ${secretDir}
            umask 077
            key="$(${pkgs.coreutils}/bin/cat ${config.sops.secrets."hermes/apiServer/stricknaniKey".path})"
            [[ -n "$key" ]]
            tmp="$(${pkgs.coreutils}/bin/mktemp ${secretDir}/env.XXXXXX)"
            trap '${pkgs.coreutils}/bin/rm -f "$tmp"' EXIT
            printf 'API_SERVER_KEY=%s\nHERMES_CLI_PROXY_API_KEY=%s\n' "$key" "$key" > "$tmp"
            ${pkgs.coreutils}/bin/chmod 0444 "$tmp"
            ${pkgs.coreutils}/bin/mv -f "$tmp" ${secretFile}
          )
        '';
      };
      hermes-importer-api = apiProxy.service;
      hermes-importer-model = {
        environment = {
          MODEL = routing.model.default;
          UPSTREAM = "http://127.0.0.1:${toString modelPort}";
        };
        serviceConfig = {
          ExecStart = lib.getExe modelProxy;
          LoadCredential = [
            "importer-key:${config.sops.secrets."hermes/apiServer/stricknaniKey".path}"
            "upstream-key:${config.sops.secrets."cli-proxy-api/stricknani-client-key".path}"
          ];
          DynamicUser = true;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          RestrictAddressFamilies = [
            "AF_UNIX"
            "AF_INET"
            "AF_INET6"
          ];
          IPAddressDeny = "any";
          IPAddressAllow = [
            "localhost"
            guestAddress
          ];
        };
      };
    };
  };

  containers.${name} = {
    autoStart = true;
    privateNetwork = true;
    privateUsers = "pick";
    # NixOS mounts the host daemon socket even for guests with nix.enable =
    # false. Mask the socket itself after the read-only directory bind mount.
    extraFlags = [ "--inaccessible=/nix/var/nix/daemon-socket/socket" ];
    inherit hostAddress;
    localAddress = guestAddress;
    bindMounts.${secretMount}.hostPath = secretFile;
    config = {
      imports = [
        inputs.hermes-agent.nixosModules.default
        inputs.browser-daemon.nixosModules.default
      ];
      nixpkgs.pkgs = pkgs;
      system.stateVersion = "26.11";
      nix.enable = false;
      networking = {
        defaultGateway = hostAddress;
        inherit nameservers;
        resolvconf.enable = false;
        enableIPv6 = false;
        firewall.allowedTCPPorts = [ guestApiPort ];
      };
      # nixos-container copies the host resolv.conf at startup. Its stub
      # resolver and search domains are unusable in this private network.
      environment.etc."resolv.conf".text = lib.concatMapStrings (
        server: "nameserver ${server}\n"
      ) nameservers;
      services = {
        resolved.enable = false;
        hermes-agent = {
          enable = true;
          inherit package;
          environmentFiles = [ secretMount ];
          environment = {
            API_SERVER_ENABLED = "true";
            API_SERVER_HOST = guestAddress;
            API_SERVER_PORT = toString guestApiPort;
          };
          settings = restrictedRouting // {
            agent.system_prompt = "";
            plugins.enabled = [ ];
            platform_toolsets.api_server = [ "browser-daemon-import" ];
            known_plugin_toolsets.api_server = [ "homeassistant" ];
            mcp_servers.browser-daemon-import = {
              command = lib.getExe' pkgs.browser-daemon "browser-daemon";
              args = [
                "mcp"
                "--url"
                "http://127.0.0.1:${toString browserPort}"
                "--playwright-cmd"
                (lib.getExe browserMcp)
                "--output-dir"
                "/var/lib/hermes/playwright"
              ];
              env.AI_AGENT = "hermes-stricknani";
              connect_timeout = 30;
              timeout = 90;
            };
          };
        };
        browser-daemon = {
          enable = true;
          bind = "127.0.0.1:${toString browserPort}";
          publicUrl = "http://127.0.0.1:${toString browserPort}";
          nodeName = "stricknani";
          nodeGroups = [ "cloud" ];
          peers = [ ];
          liveViewExtensions = [ ];
          secretAgent.enable = false;
          run.enable = false;
          displayMode = "per-session";
          maxSessions = 3;
          sessionMemoryMaxMB = 1024;
          memoryMax = "3G";
          cpuQuota = "200%";
          recordSessions = false;
          recordAudio = false;
          audio.enable = false;
        };
      };
      systemd.services.hermes-agent = {
        after = [ "browser-daemon.service" ];
        requires = [ "browser-daemon.service" ];
        serviceConfig = {
          ProtectHome = lib.mkForce true;
          MemoryMax = "2G";
          CapabilityBoundingSet = "";
          InaccessiblePaths = [
            "/nix/var/nix/daemon-socket"
            "/nix/var/nix/db"
          ];
          RestrictAddressFamilies = [
            "AF_UNIX"
            "AF_INET"
            "AF_INET6"
          ];
        };
      };
      systemd.services.browser-daemon.serviceConfig.InaccessiblePaths = [
        "/nix/var/nix/daemon-socket"
        "/nix/var/nix/db"
      ];

    };
  };

  networking = {
    nat.internalInterfaces = [ interface ];
    # These chains run before the general host firewall. Packets from the guest
    # can reach only the model proxy and public web/DNS destinations; do not
    # grant the container's virtual interface trusted mesh membership.
    nftables.tables.hermes-importer = {
      family = "inet";
      content = ''
        chain input {
          type filter hook input priority filter - 10; policy accept;
          iifname "${interface}" ip saddr != ${guestAddress} drop
          iifname "${interface}" meta nfproto ipv6 drop
          iifname "${interface}" ct state established,related accept
          iifname "${interface}" ip daddr ${hostAddress} tcp dport ${toString modelProxyPort} accept
          iifname "${interface}" drop
          tcp dport ${toString modelProxyPort} ip daddr ${hostAddress} drop
        }
        chain forward {
          type filter hook forward priority filter - 10; policy accept;
          oifname "${interface}" ct state established,related accept
          oifname "${interface}" drop
          iifname "${interface}" ip saddr != ${guestAddress} drop
          iifname "${interface}" meta nfproto ipv6 drop
          iifname "${interface}" oifname != "${config.networking.nat.externalInterface}" drop
          iifname "${interface}" ip daddr { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.0.0.0/24, 192.0.2.0/24, 192.168.0.0/16, 198.18.0.0/15, 198.51.100.0/24, 203.0.113.0/24, 224.0.0.0/4, 240.0.0.0/4 } drop
          iifname "${interface}" ip daddr { 1.1.1.1, 9.9.9.9 } udp dport 53 accept
          iifname "${interface}" ip daddr { 1.1.1.1, 9.9.9.9 } tcp dport 53 accept
          iifname "${interface}" tcp dport { 80, 443 } accept
          iifname "${interface}" drop
        }
      '';
    };
    firewall.extraInputRules = ''
      iifname "${interface}" ip saddr ${guestAddress} ip daddr ${hostAddress} tcp dport ${toString modelProxyPort} accept
    '';
  };
}
