{ config, ... }:
let
  wildcardCert = "wildcard.${config.domains.main}";
in
{
  imports = [
    ../../modules/container-services.nix
    ../../services/ai-memory.nix
    ../../services/alles.nix
    ../../services/anika-blue.nix
    ../../services/archivebox.nix
    ../../services/atuin.nix
    ../../services/http/sso-bypass.nix
    ../../services/backups/bitwarden.nix
    ../../services/bichon.nix
    ../../services/bentopdf.nix
    ../../services/changedetection-io-container.nix
    ../../services/dawarich.nix
    ../../services/endurain.nix
    ../../services/filebrowser-quantum.nix
    ../../services/forgejo.nix
    ../../services/gitea-mirror.nix
    ../../services/github-backup.nix
    ../../services/harmonia.nix
    ../../services/http/home-assistant.nix
    ../../services/http/adbhub.nix
    ../../services/http/maoline.nix
    ../../services/http/postamt.nix
    ../../services/http/print-scan.nix
    ../../services/http/tmux-harness-web.nix
    ../../services/hermes.nix
    ../../services/http/static.nix
    ../../services/http
    ../../services/immich.nix
    ../../services/kanidm
    ../../services/kanidm/proxy.nix
    ../../services/karakeep.nix
    ../../services/linkding.nix
    ../../services/linkwarden.nix
    ../../services/luks-ssh-unlock/homelab.nix
    ../../services/matrix.nix
    ../../services/mealie.nix
    ../../services/monero-wallet-rpc-sync-receiver.nix
    ../../services/n8n.nix
    ../../services/netbox.nix
    ../../services/nextcloud.nix
    ../../services/opentodo.nix
    ../../services/paperless-ngx.nix
    ../../services/peek.nix
    ../../services/pinchflat.nix
    ../../services/podsync.nix
    ../../services/poor-tools.nix
    ../../services/postgresql.nix
    ../../services/restic-remote.nix
    ../../services/searxng.nix
    ../../services/http/static-sites.nix
    ../../services/stricknani.nix
    ../../services/tagesschau.nix
    ../../services/taskwarrior
    ../../services/trek.nix
    ../../services/turris-ssh-tunnel.nix
    ../../services/vaultwarden.nix
    ../../services/vdirsyncer.nix
    ../../services/wallos.nix
    ../../services/whoami.nix
    ../../services/wishlist.nix
    ./restic.nix
    ./syncthing.nix
  ];

  services = {
    containerServices = {
      enable = true;
      defaultEnableACMEForDefaultHosts = false;
      defaultUseACMEHostForDefaultHosts = wildcardCert;
    };
    lb-backend = {
      port = 9444;
      loadBalancerName = "lb.${config.domains.main}";
    };
    # Many vhosts: a restart keeps every site down for several seconds.
    nginx.enableReload = true;
    nginx.rejectUnknownHosts = true;
    kanidm = {
      replicationPeer = {
        origin = "repl://oci-01.${config.domains.vpn}:8444";
        certificateSecret = "kanidm/replication-peer-certificate";
      };
      server.settings.replication = {
        origin = "repl://${config.networking.hostName}.${config.domains.vpn}:8444";
        bindaddress = "0.0.0.0:8444";
      };
    };
    luks-ssh-unlock.helper = {
      enable = true;
      adminUsers = [ config.mainUser.username ];
    };
  };

  programs.zsh.shellAliases.lsu = "luks-ssh-unlock";

  security.acme.certs."${wildcardCert}" = {
    domain = "*.${config.domains.main}";
    group = "nginx";
  };
}
