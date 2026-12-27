{
  config,
  inputs,
  pkgs,
  ...
}:
let
  deviceGroups = import (inputs.nixos-config-private.outPath + "/data/syncthing/device-groups.nix");
  personalDevices = deviceGroups.servers ++ deviceGroups.laptops ++ deviceGroups.phones;
  documentsDevices = personalDevices ++ deviceGroups.documentsPhones;
in
{
  imports = [
    ../../../services/syncthing
    ../../../modules/syncthing/tui.nix
  ];

  services.syncthing.tui = {
    enable = true;
    user = config.mainUser.username;
    homeDirectory = config.mainUser.homeDirectory;
    configXml = "${config.mainUser.homeDirectory}/.config/syncthing/config.xml";
  };

  # Folder ids must match the server's (hosts/rofl-10/syncthing.nix) for
  # Syncthing to pair them up automatically -- no manual "accept" step on
  # first connect. Paths default to ~/<label> on clients.
  services.syncthing.managed.folders = {
    documents = {
      label = "Documents";
      devices = documentsDevices;
    };
    music = {
      label = "Music";
      devices = personalDevices;
    };
    pictures = {
      label = "Pictures";
      devices = personalDevices;
    };
    backups = {
      label = "Backups";
      devices = personalDevices;
      # Several hundred thousand files, so a full scan is expensive.
      rescanInterval = 24 * 60 * 60;
    };
  };

  home-manager.users.${config.mainUser.username} = {
    home.packages = [
      pkgs.syncthingtui
      pkgs.stui
    ];
  };
}
