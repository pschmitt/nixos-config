{ config, ... }:
{
  imports = [
    ../../services/kanidm/proxy.nix
    ../../services/kanidm/server.nix
  ];

  services.lb-backend = {
    port = 9444;
    plainPort = 9443;
  };

  # Serve the issuer locally too, so SSO here keeps working when the load
  # balancer is gone and DNS points at this host (./lb-backend.nix).
  networking.hosts."127.0.0.1" = [ config.services.kanidm.server.settings.domain ];

  services.kanidm = {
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
