{
  config,
  lib,
  pkgs,
  ...
}:
let
  host = "id.${config.domains.main}";
  cfg = config.services.kanidm;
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
  options.services.kanidm.ingress = {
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
      serviceConfig.SupplementaryGroups = [ certificate.group ];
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
          useACMEHost = host;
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
