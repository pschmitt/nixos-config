{
  config,
  inputs,
  pkgs,
  ...
}:
let
  # syncthingtui auto-discovers its API key/address from a local user's own
  # config.xml, but rofl-10's Syncthing runs as the system "syncthing" user
  # -- not reachable that way when pschmitt runs it over SSH. Reuse the
  # api_key services.syncthing.tui below already resolves into
  # ~/.config/stui/config.yaml instead of re-deriving it separately.
  syncthingtuiWrapped = pkgs.writeShellScriptBin "syncthingtui" ''
    set -euo pipefail
    api_key=$(${pkgs.gnused}/bin/sed -n 's/^api_key: "\(.*\)"$/\1/p' ~/.config/stui/config.yaml)
    exec ${pkgs.syncthingtui}/bin/syncthingtui -address 127.0.0.1:8384 -api-key "$api_key" "$@"
  '';

  deviceGroups = import (inputs.nixos-config-private.outPath + "/data/syncthing/device-groups.nix");
  personalDevices = deviceGroups.servers ++ deviceGroups.laptops ++ deviceGroups.phones;
  documentsDevices = personalDevices ++ deviceGroups.documentsPhones;
in
{
  imports = [
    ../../services/syncthing
    ../../services/syncthing/web.nix
    ../../modules/syncthing/tui.nix
  ];

  environment.systemPackages = [
    syncthingtuiWrapped
    pkgs.stui
  ];

  services = {
    syncthing.tui = {
      enable = true;
      user = config.mainUser.username;
      homeDirectory = config.mainUser.homeDirectory;
      configXml = "/var/lib/syncthing/.config/syncthing/config.xml";
    };

    syncthing.managed = {
      folders = {
        documents = {
          label = "Documents";
          dir = "/mnt/data/srv/syncthing/documents";
          # Private papers: closed to every other account on this shared
          # host. Nextcloud serves the folder (its /Documents external
          # storage), paperless-forwarder feeds Paperless from it. Hermes
          # gets only recent scans, copied by hermes-scans-inbox.
          mode = "0750";
          readers = [
            "nextcloud"
            "paperless"
          ];
          devices = documentsDevices;
          # Allow this server to push local edits back out, unlike the
          # receive-only default for other folders.
          type = "sendreceive";
        };
        music = {
          label = "Music";
          dir = "/mnt/data/srv/syncthing/music";
          devices = personalDevices;
        };
        pictures = {
          label = "Pictures";
          dir = "/mnt/data/srv/syncthing/pictures";
          devices = personalDevices;
        };
        backups = {
          label = "Backups";
          dir = "/mnt/data/srv/syncthing/backups";
          devices = personalDevices;
        };
      };
    };

    nginx.virtualHosts."sync.${config.domains.main}" = {
      enableACME = true;
      forceSSL = true;
      basicAuthFile = config.sops.secrets."htpasswd".path;

      locations."/" = {
        proxyPass = "http://127.0.0.1:8384";
        proxyWebsockets = true;
        recommendedProxySettings = true;
      };
    };
  };
}
