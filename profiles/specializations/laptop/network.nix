{ config, ... }:
{
  # FIXME Disable wait-online services, this somehow results in NM not being started at all.
  # systemd.network.wait-online.enable = false;
  # systemd.services.NetworkManager-wait-online.enable = false;

  # Enable NetworkManager
  networking = {
    networkmanager = {
      enable = true;
      dns = "systemd-resolved";
    };
  };

  users.users."${config.mainUser.username}".extraGroups = [ "networkmanager" ];

  services = {
    netbird.setupKeyName = "laptop";

    # The home LAN is reached through NetBird (policy "laptops → Home LAN"),
    # which prefers directly attached networks on its own. Explicitly false:
    # tailscaled remembers the setting, dropping the flag would not reset it.
    tailscale.extraSetFlags = [
      "--accept-routes=false"
    ];
  };
}
