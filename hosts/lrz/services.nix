{ config, ... }:
{
  services = {
    # maoline (on fnuc) holds the remote unlock of a VM it suspects was
    # copied or tampered with, on every host that unlocks it. Plain helper
    # users may place holds but not release them.
    luks-ssh-unlock.helper = {
      enable = true;
      users = [ config.mainUser.username ];
    };

    # kmscon's GL text renderer fails on lrz's AMD Raven GPU (glyph texture
    # upload: INVALID_OPERATION), leaving the console black. Use software.
    kmscon.config.hwaccel = false;

    watchyourlan.interfaces = [
      "hass-br0"
      "wlp2s0"
    ];
  };
}
