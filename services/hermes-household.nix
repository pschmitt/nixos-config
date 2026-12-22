# Household staging gateway. Retain the named Anika profile and its original
# in-container paths so sessions, uploads and learned skills can be migrated
# without changing the user-facing session namespace.
{
  settings,
  hermesHaPlugin,
  scansInbox,
  signalCliPort,
  signalMainRelayPort,
}:
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  name = "h-anika";
  interface = "ve-${name}";
  hostAddress = "192.168.253.3";
  guestAddress = "192.168.253.4";
  apiPort = 8644;
  guestApiPort = 8642;
  modelPort = config.services.cli-proxy-api.settings.server.port;
  modelProxyPort = 8318;
  haPort = 8124;
  haHttpPort = 18124;
  haHost = "ha.${config.domains.main}";
  mailHost = "mail.${config.domains.main}";
  nameservers = [
    "1.1.1.1"
    "9.9.9.9"
  ];
  stateDir = "/srv/hermes";
  profile = "${stateDir}/.hermes/profiles/anika";
  uploadDir = "/var/lib/alles-hermes-anika-uploads";
  oldUploadDir = "/var/lib/alles-hermes-uploads";
  secretDir = "/run/hermes-household-secret";
  package = config.services.hermes-agent.package;
  householdKey = config.sops.secrets."hermes/apiServer/anikaKey".path;
  upstreamKey = config.sops.secrets."cli-proxy-api/hermes-client-key".path;
  haToken = config.sops.secrets."alles/haToken/abergmann".path;
  mailPassword = config.sops.secrets."hermes/mail/anika-password".path;
  # Signal: the shared signal-cli account stays on the host. Each gateway
  # gets a filtered view through hermes-signal-relay (main: everyone but
  # Anika; household: only Anika and the allowed groups, replies only to
  # them). signalEnabled = false takes the household gateway off Signal
  # (the main gateway then no longer answers Anika either).
  signalEnabled = true;
  signalDaemonPort = signalCliPort;
  signalRelayPort = 8715;
  signalSecret = secret: config.sops.secrets."hermes/signal/${secret}".path;
  signalRelay = pkgs.writers.writePython3Bin "hermes-signal-relay" {
    libraries = [ pkgs.python3Packages.aiohttp ];
  } (builtins.readFile ./scripts/hermes-signal-relay.py);
  signalProxy = pkgs.writers.writePython3Bin "hermes-signal-attachment-proxy" {
    libraries = [ pkgs.python3Packages.aiohttp ];
  } (builtins.readFile ./scripts/hermes-signal-attachment-proxy.py);
  relayService = role: extraCredentials: {
    after = [ "signal-cli-daemon.service" ];
    environment = {
      SIGNAL_RELAY_ROLE = role;
      SIGNAL_UPSTREAM = "http://127.0.0.1:${toString signalDaemonPort}";
    };
    serviceConfig = {
      ExecStart = lib.getExe signalRelay;
      LoadCredential = [
        "account:${signalSecret "account"}"
        "allowed-users:${signalSecret "allowed-users"}"
        "household-user:${signalSecret "anika-user-id"}"
        "group-allowed-users:${signalSecret "group-allowed-users"}"
      ]
      ++ extraCredentials;
      Restart = "on-failure";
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
  restrictedSettings = lib.recursiveUpdate settings {
    providers.cli-proxy-api.base_url = "http://${hostAddress}:${toString modelProxyPort}/v1";
    fallback_providers = [ ];
    mcp_servers.mail.env.MAIL_PASSWORD_FILE = "${profile}/.mail-password";
    mcp_servers.scans.env.SCAN_SOURCE_DIR = scansInbox;
  };
  profileConfig = (pkgs.formats.yaml { }).generate "hermes-household-profile.yaml" restrictedSettings;
  modelProxy = pkgs.writers.writePython3Bin "hermes-household-model-proxy" {
    libraries = [ pkgs.python3Packages.aiohttp ];
  } (builtins.readFile ./scripts/hermes-importer-model-proxy.py);
  adminChat = pkgs.writers.writePython3Bin "hermes-anika-chat" { } (
    builtins.readFile ./scripts/hermes-household-chat.py
  );
  proxy = listen: target: {
    socket = {
      wantedBy = [ "sockets.target" ];
      socketConfig = {
        ListenStream = listen;
        FreeBind = true;
      };
    };
    service.serviceConfig = {
      ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd ${target}";
      DynamicUser = true;
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
    };
  };
  apiProxy = proxy "127.0.0.1:${toString apiPort}" "${guestAddress}:${toString guestApiPort}";
  haProxy = proxy "${hostAddress}:${toString haPort}" "127.0.0.1:${toString haHttpPort}";
  smtpProxy = proxy "${hostAddress}:465" "${mailHost}:465";
  imapProxy = proxy "${hostAddress}:993" "${mailHost}:993";
  # Only these scoped host-side service endpoints are accessible from the guest.
  hostPorts = lib.concatMapStringsSep ", " toString [
    modelProxyPort
    haPort
    signalRelayPort
    465
    993
  ];
in
{
  environment.systemPackages = [ adminChat ];
  users.groups.hermes-household-uploads.gid = 2901;

  sops.secrets = {
    "hermes/apiServer/anikaKey".restartUnits = [
      "container@${name}.service"
      "hermes-household-model.service"
    ];
    "cli-proxy-api/hermes-client-key".restartUnits = [ "hermes-household-model.service" ];
    "alles/haToken/abergmann".restartUnits = [ "container@${name}.service" ];
    "hermes/mail/anika-password".restartUnits = [ "container@${name}.service" ];
  };

  systemd = {
    tmpfiles.rules = [ "d ${uploadDir} 2710 alles hermes-household-uploads 7d -" ];
    sockets = {
      hermes-household-api = apiProxy.socket;
      hermes-household-ha = haProxy.socket;
      hermes-household-smtp = smtpProxy.socket;
      hermes-household-imap = imapProxy.socket;
      hermes-household-model = {
        wantedBy = [ "sockets.target" ];
        socketConfig = {
          ListenStream = "${hostAddress}:${toString modelProxyPort}";
          FreeBind = true;
        };
      };
      hermes-signal-relay-main = {
        wantedBy = [ "sockets.target" ];
        socketConfig.ListenStream = "127.0.0.1:${toString signalMainRelayPort}";
      };
      hermes-signal-relay-household = {
        wantedBy = [ "sockets.target" ];
        socketConfig = {
          ListenStream = "${hostAddress}:${toString signalRelayPort}";
          FreeBind = true;
        };
      };
    };
    services = {
      # alles writes Anika's chat uploads here (services/alles.nix); its unit
      # only allows the module's own upload directory by default.
      alles.serviceConfig.ReadWritePaths = [ uploadDir ];
      "container@${name}" = {
        requires = [ "nftables.service" ];
        after = [
          "nftables.service"
          "systemd-tmpfiles-setup.service"
        ];
        preStart = lib.mkBefore ''
          (
            ${pkgs.coreutils}/bin/install -d -m 0700 ${secretDir}
            ${pkgs.coreutils}/bin/install -d -m 2750 -o ${config.services.syncthing.user} -g hermes-scans ${scansInbox}
            ${pkgs.coreutils}/bin/install -d -m 2710 -o alles -g hermes-household-uploads ${uploadDir}
            umask 077
            profile_key="$(${pkgs.coreutils}/bin/cat ${householdKey})"
            ha_token="$(${pkgs.coreutils}/bin/cat ${haToken})"
            gateway_key="$(${pkgs.openssl}/bin/openssl rand -hex 32)"
            [[ -n "$profile_key" && -n "$ha_token" && -n "$gateway_key" ]]
            tmp="$(${pkgs.coreutils}/bin/mktemp -d ${secretDir}/prepare.XXXXXX)"
            trap '${pkgs.coreutils}/bin/rm -rf -- "$tmp"' EXIT
            printf 'API_SERVER_KEY=%s\nHERMES_CLI_PROXY_API_KEY=%s\n' "$gateway_key" "$profile_key" > "$tmp/gateway.env"
            printf 'API_SERVER_KEY=%s\nHERMES_CLI_PROXY_API_KEY=%s\nHASS_URL=http://${hostAddress}:${toString haPort}\nHASS_TOKEN=%s\n' \
              "$profile_key" "$profile_key" "$ha_token" > "$tmp/profile.env"
            ${lib.optionalString signalEnabled ''
              signal_user="$(${pkgs.coreutils}/bin/cat ${signalSecret "anika-user-id"})"
              {
                printf 'SIGNAL_HTTP_URL=http://127.0.0.1:${toString signalDaemonPort}\n'
                printf 'SIGNAL_ACCOUNT=%s\n' "$(${pkgs.coreutils}/bin/cat ${signalSecret "account"})"
                printf 'SIGNAL_ALLOWED_USERS=%s\n' "$signal_user"
                printf 'SIGNAL_GROUP_ALLOWED_USERS=%s\n' "$(${pkgs.coreutils}/bin/cat ${signalSecret "group-allowed-users"})"
                printf 'SIGNAL_REQUIRE_MENTION=true\n'
                printf 'HERMES_ANIKA_SIGNAL_USER_ID=%s\n' "$signal_user"
              } >> "$tmp/gateway.env"
              printf 'SIGNAL_HOME_CHANNEL=%s\n' "$signal_user" >> "$tmp/profile.env"
            ''}
            printf '%s\n' "$profile_key" > "$tmp/signal-relay-key"
            ${pkgs.coreutils}/bin/install -m 0400 ${mailPassword} "$tmp/mail-password"
            for file in gateway.env profile.env mail-password signal-relay-key
            do
              ${pkgs.coreutils}/bin/chmod 0444 "$tmp/$file"
              ${pkgs.coreutils}/bin/mv -f "$tmp/$file" ${secretDir}/"$file"
            done
          )
        '';
      };
      hermes-signal-relay-main = relayService "main" [ ];
      hermes-signal-relay-household = relayService "household" [ "household-key:${householdKey}" ];
      hermes-household-api = apiProxy.service;
      hermes-household-ha = haProxy.service;
      hermes-household-smtp = smtpProxy.service;
      hermes-household-imap = imapProxy.service;
      hermes-household-model = {
        environment = {
          MODEL = settings.model.default;
          UPSTREAM = "http://127.0.0.1:${toString modelPort}";
        };
        serviceConfig = {
          ExecStart = lib.getExe modelProxy;
          LoadCredential = [
            "importer-key:${householdKey}"
            "upstream-key:${upstreamKey}"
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

  # Fixed HTTPS upstream and Host/SNI. The guest cannot use this endpoint to
  # select another nginx vhost or reach the Home Assistant management UI.
  services.nginx.virtualHosts.hermes-household-ha-proxy = {
    listen = [
      {
        addr = "127.0.0.1";
        port = haHttpPort;
      }
    ];
    locations = {
      "/api/" = {
        proxyPass = "https://${haHost}";
        proxyWebsockets = true;
        recommendedProxySettings = false;
        extraConfig = ''
          proxy_set_header Host ${haHost};
          proxy_set_header X-Forwarded-Proto https;
          proxy_ssl_server_name on;
          proxy_ssl_name ${haHost};
          proxy_ssl_verify on;
          proxy_ssl_verify_depth 4;
          proxy_ssl_trusted_certificate ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt;
          proxy_read_timeout 180s;
        '';
      };
      "/".return = "404";
    };
  };

  containers.${name} = {
    autoStart = true;
    privateNetwork = true;
    privateUsers = "pick";
    inherit hostAddress;
    localAddress = guestAddress;
    # Read-only idmapped mounts give the guest the same group permissions as a
    # host reader without exposing host group membership or the main upload tree.
    extraFlags = [
      "--inaccessible=/nix/var/nix/daemon-socket/socket"
      "--bind-ro=${scansInbox}:${scansInbox}:idmap"
      "--bind-ro=${uploadDir}:${uploadDir}:idmap"
      "--bind-ro=${uploadDir}:${oldUploadDir}:idmap"
    ];
    bindMounts = {
      "/root/household-gateway.env".hostPath = "${secretDir}/gateway.env";
      "/root/household-profile.env".hostPath = "${secretDir}/profile.env";
      "/root/household-mail-password".hostPath = "${secretDir}/mail-password";
      "/root/household-signal-relay-key".hostPath = "${secretDir}/signal-relay-key";
    };
    config = {
      imports = [ inputs.hermes-agent.nixosModules.default ];
      nixpkgs.pkgs = pkgs;
      system.stateVersion = "26.11";
      nix.enable = false;
      networking = {
        defaultGateway = hostAddress;
        inherit nameservers;
        resolvconf.enable = false;
        enableIPv6 = false;
        hosts.${hostAddress} = [ mailHost ];
        firewall.allowedTCPPorts = [ guestApiPort ];
      };
      environment.etc."resolv.conf".text = lib.concatMapStrings (
        server: "nameserver ${server}\n"
      ) nameservers;
      users.groups = {
        hermes-household-uploads.gid = 2901;
        hermes-scans.gid = 2902;
      };
      users.users.hermes.extraGroups = [
        "hermes-household-uploads"
        "hermes-scans"
      ];

      services = {
        resolved.enable = false;
        hermes-agent = {
          enable = true;
          inherit package stateDir;
          environmentFiles = [ "/root/household-gateway.env" ];
          environment = {
            API_SERVER_ENABLED = "true";
            API_SERVER_HOST = guestAddress;
            API_SERVER_PORT = toString guestApiPort;
          };
          settings = {
            inherit (restrictedSettings) model providers fallback_providers;
            gateway.multiplex_profiles = true;
            agent.system_prompt = "";
            plugins.enabled = [ ];
            platform_toolsets.api_server = [ "no_mcp" ];
          }
          // lib.optionalAttrs signalEnabled {
            # Same Signal behaviour as the main gateway (services/hermes.nix).
            display.platforms.signal.interim_assistant_messages = true;
            profile_routes = [
              {
                name = "anika-signal";
                platform = "signal";
                profile = "anika";
                user_id = "\${HERMES_ANIKA_SIGNAL_USER_ID}";
              }
            ];
          };
        };
      };

      # The gateway's Signal adapter talks to 127.0.0.1:${toString signalDaemonPort} as if
      # it were signal-cli. This proxy forwards to the household relay and
      # turns outgoing file paths into data URIs, since signal-cli on the host
      # cannot read guest paths. It shares the gateway's private /tmp.
      systemd.services.hermes-signal-proxy = {
        wantedBy = [ "multi-user.target" ];
        before = [ "hermes-agent.service" ];
        unitConfig.JoinsNamespaceOf = "hermes-agent.service";
        environment = {
          SIGNAL_RELAY_URL = "http://${hostAddress}:${toString signalRelayPort}";
          SIGNAL_MEDIA_DIRS = "${stateDir}:/tmp";
        };
        serviceConfig = {
          ExecStart = lib.getExe signalProxy;
          LoadCredential = [ "relay-key:/root/household-signal-relay-key" ];
          User = "hermes";
          Group = "hermes";
          Restart = "on-failure";
          PrivateTmp = true;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          CapabilityBoundingSet = "";
        };
      };
      # The upstream module manages the gateway home. Install the named profile
      # before boot, with the same paths and namespace as the existing profile.
      system.activationScripts.hermes-household-profile = lib.stringAfter [ "hermes-agent-setup" ] ''
        (
          set -euo pipefail
          as_user=(${pkgs.util-linux}/bin/runuser -u hermes --)
          "''${as_user[@]}" ${pkgs.coreutils}/bin/install -d -m 0750 ${profile}/{cron,sessions,logs,memories,plugins/homeassistant}
          "''${as_user[@]}" ${pkgs.coreutils}/bin/install -m 0640 ${profileConfig} ${profile}/config.yaml
          ${pkgs.coreutils}/bin/cat /root/household-profile.env | "''${as_user[@]}" ${pkgs.bash}/bin/bash -c 'umask 077; cat > "$1"' -- ${profile}/.env
          ${pkgs.coreutils}/bin/cat /root/household-mail-password | "''${as_user[@]}" ${pkgs.bash}/bin/bash -c 'umask 077; cat > "$1"' -- ${profile}/.mail-password
          "''${as_user[@]}" ${pkgs.coreutils}/bin/chmod 0600 ${profile}/.env ${profile}/.mail-password
          "''${as_user[@]}" ${pkgs.coreutils}/bin/ln -sfn ${hermesHaPlugin} ${profile}/plugins/nix-managed-homeassistant
        )
      '';
      systemd.services.hermes-agent.serviceConfig = {
        ProtectHome = lib.mkForce true;
        MemoryMax = "3G";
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
  };

  networking = {
    nat.internalInterfaces = [ interface ];
    nftables.tables.hermes-household = {
      family = "inet";
      content = ''
        chain input {
          type filter hook input priority filter - 10; policy accept;
          iifname "${interface}" ip saddr != ${guestAddress} drop
          iifname "${interface}" meta nfproto ipv6 drop
          iifname "${interface}" ct state established,related accept
          iifname "${interface}" ip daddr ${hostAddress} tcp dport { ${hostPorts} } accept
          iifname "${interface}" drop
          ip daddr ${hostAddress} tcp dport { ${hostPorts} } drop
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
      iifname "${interface}" ip saddr ${guestAddress} ip daddr ${hostAddress} tcp dport { ${hostPorts} } accept
    '';
  };
}
