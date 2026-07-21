{
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    ./hardware-configuration.nix

    ../../profiles/server

    ../../services/nfs/nfs-server.nix

    ../../services/audiobookshelf.nix
    ../../services/authelia-nginx-bypass.nix
    # ../../services/calibre.nix  # superseded by a service in the private repo
    ../../services/http.nix
    ../../services/stash.nix
    ../../services/tor.nix

    ./container-services.nix
    ./monit.nix
    ./restic.nix
  ];

  hardware = {
    cattle = false;
    serverType = "openstack";
  };

  services.nfsExports = {
    enable = true;
    exports = [
      "audiobooks"
      "books"
      "srv"
      "videos"
    ];
  };

  # Enable networking
  networking = {
    hostName = lib.strings.trim (builtins.readFile ./HOSTNAME);
  };

  environment.systemPackages = with pkgs; [ yt-dlp ];
}
