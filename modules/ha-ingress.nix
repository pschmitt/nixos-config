{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ha-ingress;
  failover = cfg.dnsFailover;

  failoverScript = pkgs.writeShellApplication {
    name = "ha-ingress-dns-failover";
    runtimeInputs = [
      pkgs.curl
      pkgs.dig
      pkgs.gawk
      pkgs.gnugrep
      pkgs.jq
    ];
    text = builtins.readFile ./scripts/ha-ingress-dns-failover.sh;
  };

  stateDirectory = "ha-ingress-dns-failover";
in
{
  options.services.ha-ingress = {
    backendPort = lib.mkOption {
      type = lib.types.nullOr lib.types.port;
      default = null;
      description = ''
        HTTPS port the OpenStack load balancer (ha-ingress) forwards TLS to.
        Services that sit behind it add an nginx vhost listening here.
      '';
    };

    hostnames = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Public hostnames served through the load balancer. Services add
        theirs when they listen on the backend port.
      '';
    };

    dnsFailover = {
      enable = lib.mkEnableOption ''
        moving the load balancer's DNS records to this host while the load
        balancer is unreachable, and back once it has recovered
      '';

      loadBalancerName = lib.mkOption {
        type = lib.types.str;
        description = "DNS name that always resolves to the load balancer.";
      };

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
      # Cloud security groups limit this port to the load balancer.
      networking.firewall.allowedTCPPorts = lib.optional (cfg.backendPort != null) cfg.backendPort;
    }

    (lib.mkIf failover.enable {
      systemd.services.ha-ingress-dns-failover = {
        description = "Move ha-ingress DNS records to this host while the load balancer is down";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        environment = {
          HOSTNAMES = lib.concatStringsSep " " (lib.unique cfg.hostnames);
          LB_NAME = failover.loadBalancerName;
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

      systemd.timers.ha-ingress-dns-failover = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "1min";
          OnUnitActiveSec = failover.interval;
          AccuracySec = "1s";
        };
      };

      services.monit.checks.ha-ingress-dns-failover = {
        type = "program";
        path = toString (
          pkgs.writeShellScript "ha-ingress-failed-over" ''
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
