{ config, ... }:

let
  domain = config.custom.mainDomain;
  inherit (config.networking) hostName;
  mkHost = subdomain: "${subdomain}.${domain}";
  mkHostWithNode = subdomain: "${subdomain}.${hostName}.${domain}";

in
{
  imports = [
    ../../modules/container-services.nix
  ];

  custom.containerServices = {
    enable = true;
    services = {
        port = 8096;
        hosts = [
          (mkHost "tv")
          (mkHostWithNode "jelly")
          (mkHost "jelly")
          (mkHost "media")
        ];
        monitoring = {
        };
      };
        port = 5055;
        hosts = [
        ];
        monitoring = {
        };

        auth.type = "sso";
      };
      pp = {
        port = 7827;
        hosts = [ (mkHost "pp") ];
        monitoring = {
          composeYaml = "stash";
          group = "piracy";
        };
      };
        port = 8265;
        hosts = [
        ];
      };
    };
  };
}
