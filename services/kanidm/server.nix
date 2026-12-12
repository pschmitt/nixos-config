{
  config,
  lib,
  pkgs,
  ...
}:
let
  host = "id.${config.domains.main}";
  cfg = config.services.kanidm;
  peer = cfg.replicationPeer;
  replication = cfg.server.settings.replication or null;
  replicationPort = lib.last (lib.splitString ":" replication.bindaddress);
  replicationInterfaces = [
    "lo"
  ]
  ++ lib.optionals config.services.netbird.enable (
    map (client: client.interface) (builtins.attrValues config.services.netbird.clients)
  )
  ++ lib.optional config.services.tailscale.enable config.services.tailscale.interfaceName;
  replicatedConfig = config.sops.templates."kanidm/server.toml";
  certificate = config.security.acme.certs.${host};
  proxy = {
    # Enrollment links carry a one-time token in the query string.
    extraConfig = "access_log off;";
    locations."/" = {
      proxyPass = "https://${cfg.server.settings.bindaddress}";
      recommendedProxySettings = false;
      extraConfig = ''
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_ssl_name ${host};
        proxy_ssl_server_name on;
        proxy_ssl_trusted_certificate ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt;
        proxy_ssl_verify on;
        proxy_ssl_verify_depth 3;
      '';
    };
  };
in
{
  options.services.kanidm = {
    ingress = {
      public = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Serve the issuer on the regular public HTTPS listener.";
      };
      backendPort = lib.mkOption {
        type = lib.types.nullOr lib.types.port;
        default = null;
        description = "Separate HTTPS port for a load balancer to reach Kanidm.";
      };
    };
    replicationPeer = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.submodule {
          options = {
            origin = lib.mkOption {
              type = lib.types.str;
              description = "Replication URL of the other Kanidm server.";
            };
            certificateSecret = lib.mkOption {
              type = lib.types.str;
              description = "SOPS secret name for the peer's base64 replication certificate.";
            };
            automaticRefresh = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = "Replace this server's database from the peer when they diverge. Set on one side only.";
            };
          };
        }
      );
      default = null;
      description = "A trusted peer for mutual database replication.";
    };
  };

  config = {
    services.kanidm = {
      package = lib.mkDefault pkgs.kanidm_1_12;
      server = {
        enable = true;
        settings = {
          domain = host;
          origin = "https://${host}";
          tls_chain = "${certificate.directory}/fullchain.pem";
          tls_key = "${certificate.directory}/key.pem";
          http_client_address_info.x-forward-for = [ "127.0.0.1" ];
          online_backup.versions = 7;
        };
      };
      client = {
        enable = true;
        settings.uri = cfg.server.settings.origin;
      };
    };

    security.acme.certs.${host} = {
      domain = host;
      group = "kanidm-tls";
      reloadServices = [ "kanidm.service" ];
    };
    users.groups.kanidm-tls = { };
    systemd.services.nginx.serviceConfig.SupplementaryGroups = [ certificate.group ];
    systemd.services.kanidm = {
      after = [ "acme-${host}.service" ];
      wants = [ "acme-${host}.service" ];
      serviceConfig = {
        SupplementaryGroups = [ certificate.group ];
        BindReadOnlyPaths = lib.mkIf (peer != null) [ replicatedConfig.path ];
        ExecStart = lib.mkIf (peer != null) (
          lib.mkForce "${cfg.package}/bin/kanidmd server -c ${replicatedConfig.path}"
        );
      };
    };

    environment.etc."kanidm/server.toml".source = lib.mkIf (peer != null) (
      lib.mkForce replicatedConfig.path
    );

    sops.secrets = lib.optionalAttrs (peer != null) {
      ${peer.certificateSecret} = config.sops.mkHostSecret { };
    };

    sops.templates."kanidm/server.toml" = lib.mkIf (peer != null) {
      file = (pkgs.formats.toml { }).generate "kanidm-server.toml" (
        lib.converge (lib.filterAttrsRecursive (_: value: value != null)) (
          cfg.server.settings
          // {
            replication = cfg.server.settings.replication // {
              ${peer.origin} = {
                type = "mutual-pull";
                partner_cert = config.sops.placeholder.${peer.certificateSecret};
                automatic_refresh = peer.automaticRefresh;
              };
            };
          }
        )
      );
      owner = "kanidm";
      group = "kanidm";
      mode = "0400";
      restartUnits = [ "kanidm.service" ];
    };

    networking = {
      # Cloud security groups limit this port to the load balancer.
      firewall.allowedTCPPorts = lib.optional (cfg.ingress.backendPort != null) cfg.ingress.backendPort;

      nftables.tables.kanidm-replication = lib.mkIf (replication != null) {
        family = "inet";
        content = ''
          chain input {
            type filter hook input priority filter - 10; policy accept;
            tcp dport ${replicationPort} iifname != { ${
              lib.concatMapStringsSep ", " builtins.toJSON replicationInterfaces
            } } drop
          }
        '';
      };

      firewall.extraCommands = lib.mkIf (replication != null && !config.networking.nftables.enable) ''
        ip46tables -I nixos-fw -p tcp --dport ${replicationPort} -j DROP
        ${lib.concatMapStringsSep "\n" (interface: ''
          ip46tables -I nixos-fw -i ${lib.escapeShellArg interface} -p tcp --dport ${replicationPort} -j nixos-fw-accept
        '') replicationInterfaces}
      '';
    };

    services.nginx.virtualHosts =
      lib.optionalAttrs cfg.ingress.public {
        ${host} = proxy // {
          enableACME = true;
          forceSSL = true;
        };
      }
      // lib.optionalAttrs (cfg.ingress.backendPort != null) {
        kanidm-load-balancer = proxy // {
          serverName = host;
          # The load balancer's health check sends no SNI or Host header.
          default = true;
          useACMEHost = host;
          onlySSL = true;
          listen = [
            {
              addr = "0.0.0.0";
              port = cfg.ingress.backendPort;
              ssl = true;
            }
          ];
        };
      };
  };
}
