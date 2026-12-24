{ config, ... }:
{
  imports = [
    ../../services/nfs/nfs-server.nix
    ../../services/nfs/nfs-client.nix
  ];

  services.nfsExports = {
    enable = true;
    clients = [ "rofl-12" ];
    # The laptops hold root's SSH key for this host anyway.
    rootClients = [
      "ge2"
      "gk4"
      "x13"
    ];
  };

  services.nfsMounts = {
    enable = true;
    server = "rofl-11.${config.domains.vpn}";
    exports = [
      "audiobooks"
      "books"
      "videos"
    ];
  };
}
