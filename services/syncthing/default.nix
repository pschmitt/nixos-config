# syncthing — declarative Syncthing with shared device list.
# ./web.nix (the GUI behind nginx and SSO on the mesh) is opt-in per host.
{
  imports = [ ./devices.nix ];

  services.syncthing.managed.enable = true;
}
