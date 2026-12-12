{ config, ... }:
{
  imports = [
    ../../services/kanidm/proxy.nix
    ../../services/kanidm/server.nix
  ];

  services.ha-ingress.backendPort = 9443;

  services.kanidm = {
    ingress.public = false;
    replicationPeer = {
      origin = "repl://rofl-10.${config.domains.vpn}:8444";
      certificateSecret = "kanidm/replication-peer-certificate";
      # Bootstrap this standby from the primary's database.
      automaticRefresh = true;
    };
    server.settings = {
      bindaddress = "127.0.0.1:8445";
      replication = {
        origin = "repl://${config.networking.hostName}.${config.domains.vpn}:8444";
        bindaddress = "0.0.0.0:8444";
      };
    };
  };
}
