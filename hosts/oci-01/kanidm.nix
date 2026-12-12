{ config, ... }:
{
  imports = [ ../../services/kanidm-server.nix ];

  services.kanidm = {
    ingress.public = false;
    server.settings = {
      bindaddress = "127.0.0.1:8445";
      replication = {
        origin = "repl://${config.networking.hostName}.${config.domains.vpn}:8444";
        bindaddress = "0.0.0.0:8444";
      };
    };
  };
}
