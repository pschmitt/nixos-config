{
  imports = [ ../../services/nfs/nfs-server.nix ];

  services.nfsExports = {
    enable = true;
    # rofl-13 to rofl-16 are the Tdarr nodes.
    clients = [
      "rofl-10"
      "rofl-13"
      "rofl-14"
      "rofl-15"
      "rofl-16"
    ];
    # The laptops hold root's SSH key for this host anyway.
    rootClients = [
      "ge2"
      "gk4"
      "x13"
    ];
    exports = [
      "audiobooks"
      "books"
      "srv"
      "videos"
    ];
  };
}
