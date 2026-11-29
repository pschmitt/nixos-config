{ config, ... }:
let
  bentopdfHost = "pdf.${config.domains.main}";
in
{
  services = {
    bentopdf = {
      enable = true;
      domain = bentopdfHost;
      nginx = {
        enable = true;
        virtualHost.acmeRoot = null;
      };
    };

    nginx.virtualHosts.${bentopdfHost} = {
      enableACME = true;
      forceSSL = true;
    };

    monit.checks.bentopdf = {
      type = "host";
      address = bentopdfHost;
      group = "services";
      conditions = ''
        if failed port 443 protocol https with timeout 15 seconds for 3 cycles then alert
      '';
    };
  };

}
