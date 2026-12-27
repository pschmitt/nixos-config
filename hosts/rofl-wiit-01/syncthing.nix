# Syncthing: the same folders as the laptops (Documents, Music, Pictures,
# Backups under ~/), running as the main user instead of the server instance
# of profiles/specializations/server, so /home on the data volume holds them.
{ lib, ... }:
{
  imports = [
    ../../profiles/specializations/laptop/syncthing.nix
    ../../services/syncthing/web.nix
  ];

  services.syncthing.managed.server = lib.mkForce false;
}
