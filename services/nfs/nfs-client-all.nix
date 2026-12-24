# Everything the file servers export: rofl-10's data and the media on rofl-11.
{ config, ... }:
{
  imports = [ ./nfs-client.nix ];

  services.nfsMounts = {
    enable = true;
    extraServers."rofl-11.${config.domains.vpn}".exports = [
      "audiobooks"
      "books"
      "videos"
    ];
  };
}
