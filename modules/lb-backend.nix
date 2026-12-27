{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.lb-backend;
  failover = cfg.dnsFailover;
  monitored = cfg.port != null && cfg.loadBalancerName != null && cfg.hostnames != [ ];

  checkScript = pkgs.writeShellApplication {
    name = "lb-check";
    runtimeInputs = [
      pkgs.curl
      pkgs.gawk
    ];
    text = builtins.readFile ./scripts/lb-check.sh;
  };

  mkCheck = target: {
    type = "program";
    path = lib.escapeShellArgs (
      [
        (lib.getExe checkScript)
        target
      ]
      ++ lib.unique cfg.hostnames
    );
    group = "network";
    conditions = ''
      if status > 0 for 3 cycles then alert
    '';
  };

  failoverScript = pkgs.writeShellApplication {
    name = "lb-dns-failover";
    runtimeInputs = [
      pkgs.curl
      pkgs.dig
      pkgs.gawk
      pkgs.gnugrep
      pkgs.jq
    ];
    text = builtins.readFile ./scripts/lb-dns-failover.sh;
  };

  stateDirectory = "lb-dns-failover";
in
{
  options.services.lb-backend = {
    port = lib.mkOption {
      type = lib.types.nullOr lib.types.port;
      default = null;
      description = ''
        HTTPS port the OpenStack load balancer forwards TLS to, with the
        PROXY protocol in front so nginx sees the client's address.
        Services that sit behind it add an nginx vhost with `listen` below.
      '';
    };

    plainPort = lib.mkOption {
      type = lib.types.nullOr lib.types.port;
      default = null;
      description = "Second backend port without the PROXY protocol, to switch the load balancer over.";
    };

    trustedAddresses = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Addresses the load balancer connects from; only their PROXY header is believed.";
    };

    listen = lib.mkOption {
      type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
      readOnly = true;
      description = "nginx `listen` value for the vhosts behind the load balancer.";
    };

    hostnames = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Public hostnames served through the load balancer. Services add
        theirs when they listen on the backend port.
      '';
    };

    loadBalancerName = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        DNS name that always resolves to the load balancer. When set on a
        backend, Monit probes every hostname through it and on the local
        backend port.
      '';
    };

    dnsFailover = {
      enable = lib.mkEnableOption ''
        moving the load balancer's DNS records to this host while the load
        balancer is unreachable, and back once it has recovered
      '';

      fallbackName = lib.mkOption {
        type = lib.types.str;
        description = "DNS name that always resolves to this host's public address.";
      };

      probeHost = lib.mkOption {
        type = lib.types.str;
        description = "Hostname whose health decides the failover.";
      };

      probePath = lib.mkOption {
        type = lib.types.str;
        default = "/status";
        description = "Path on probeHost that answers 200 when healthy.";
      };

      selfAddress = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = "Address where this host serves probeHost on port 443.";
      };

      failThreshold = lib.mkOption {
        type = lib.types.ints.positive;
        default = 3;
        description = "Consecutive failed probes before failing over.";
      };

      recoverThreshold = lib.mkOption {
        type = lib.types.ints.positive;
        default = 10;
        description = "Consecutive good probes before failing back.";
      };

      interval = lib.mkOption {
        type = lib.types.str;
        default = "20s";
        description = "How often to probe the load balancer.";
      };

      cloudflare = {
        emailFile = lib.mkOption {
          type = lib.types.path;
          description = "File with the Cloudflare account email.";
        };
        apiKeyFile = lib.mkOption {
          type = lib.types.path;
          description = "File with the Cloudflare global API key.";
        };
      };
    };
  };

  config = lib.mkMerge [
    {
      services.lb-backend.listen =
        lib.optional (cfg.port != null) {
          addr = "0.0.0.0";
          inherit (cfg) port;
          ssl = true;
          proxyProtocol = true;
        }
        ++ lib.optional (cfg.plainPort != null) {
          addr = "0.0.0.0";
          port = cfg.plainPort;
          ssl = true;
        };

      # Cloud security groups limit these ports to the load balancer.
      networking.firewall.allowedTCPPorts = lib.filter (port: port != null) [
        cfg.port
        cfg.plainPort
      ];
    }

    (lib.mkIf (cfg.port != null && cfg.trustedAddresses != [ ]) {
      # Only acts on listeners with the PROXY protocol.
      services.nginx.commonHttpConfig = ''
        ${lib.concatMapStrings (address: "set_real_ip_from ${address};\n") cfg.trustedAddresses}
        real_ip_header proxy_protocol;
      '';
    })

    (lib.mkIf monitored {
      services.monit.checks = {
        # The load balancer as clients see it.
        lb-public = mkCheck "${cfg.loadBalancerName}:443";
        # This host's backend: the load balancer hides a dead member by
        # using the other one.
        lb-backend = mkCheck "127.0.0.1:${toString cfg.port}+proxy";
      };
    })

    (lib.mkIf failover.enable {
      systemd.services.lb-dns-failover = {
        description = "Move the load balancer's DNS records to this host while it is down";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        environment = {
          HOSTNAMES = lib.concatStringsSep " " (lib.unique cfg.hostnames);
          LB_NAME = cfg.loadBalancerName;
          FALLBACK_NAME = failover.fallbackName;
          PROBE_HOST = failover.probeHost;
          PROBE_PATH = failover.probePath;
          SELF_ADDRESS = failover.selfAddress;
          FAIL_THRESHOLD = toString failover.failThreshold;
          RECOVER_THRESHOLD = toString failover.recoverThreshold;
          RESOLVER = "1.1.1.1";
        };
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe failoverScript;
          DynamicUser = true;
          StateDirectory = stateDirectory;
          LoadCredential = [
            "cloudflare-email:${failover.cloudflare.emailFile}"
            "cloudflare-api-key:${failover.cloudflare.apiKeyFile}"
          ];
        };
      };

      systemd.timers.lb-dns-failover = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "1min";
          OnUnitActiveSec = failover.interval;
          AccuracySec = "1s";
        };
      };

      services.monit.checks.lb-dns-failover = {
        type = "program";
        path = toString (
          pkgs.writeShellScript "lb-failed-over" ''
            ! ${lib.getExe pkgs.gnugrep} -qx fallback /var/lib/${stateDirectory}/mode 2>/dev/null
          ''
        );
        group = "network";
        conditions = ''
          if status > 0 then alert
        '';
      };
    })
  ];
}
