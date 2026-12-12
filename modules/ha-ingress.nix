{ config, lib, ... }:
let
  cfg = config.services.ha-ingress;
in
{
  options.services.ha-ingress.backendPort = lib.mkOption {
    type = lib.types.nullOr lib.types.port;
    default = null;
    description = ''
      HTTPS port the OpenStack load balancer (ha-ingress) forwards TLS to.
      Services that sit behind it add an nginx vhost listening here.
    '';
  };

  # Cloud security groups limit this port to the load balancer.
  config.networking.firewall.allowedTCPPorts = lib.optional (cfg.backendPort != null) cfg.backendPort;
}
