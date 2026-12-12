{ config, ... }:
# The ha-ingress load balancer lives in another cloud. Should that cloud go
# away, point its hostnames at this host, which serves all of them too.
{
  services.ha-ingress.dnsFailover = {
    enable = true;
    loadBalancerName = "ha-ingress.${config.domains.main}";
    fallbackName = "${config.networking.hostName}.${config.domains.main}";
    probeHost = config.services.kanidm.server.settings.domain;
    cloudflare = {
      emailFile = config.sops.secrets."cloudflare/email".path;
      apiKeyFile = config.sops.secrets."cloudflare/api_key".path;
    };
  };
}
