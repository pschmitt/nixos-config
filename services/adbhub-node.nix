# adbhub cluster node (laptops gk4, ge2): phones on this host's USB show up
# in fnuc's adbhub (hosts/fnuc/adbhub.nix, which lists the node in
# cluster.nodes). Headless: the host only hands its adb server to the hub,
# over the mesh (NetBird first, Tailscale as fallback), authenticated with
# the cluster's pre-shared key (adbhub/cluster-psk in the host's SOPS file).
# Nothing listens here.
{ config, inputs, ... }:
let
  hub = "fnuc";
  port = 5038;
in
{
  imports = [ inputs.adbhub.nixosModules.default ];

  # Same value as on the hub.
  sops.secrets."adbhub/cluster-psk" = config.sops.mkHostSecret {
    restartUnits = [ "adbhub.service" ];
  };

  services.adbhub = {
    enable = true;
    user = config.mainUser.username;
    web.enable = false;
    cluster = {
      hub.routes = [
        "${hub}.${config.domains.netbird}:${toString port}"
        "${hub}.${config.domains.tailscale}:${toString port}"
      ];
      pskFile = config.sops.secrets."adbhub/cluster-psk".path;
    };
  };
}
