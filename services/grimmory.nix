{ config, pkgs, ... }:
let
  mainDomain = config.domains.main;
  hostName = "grimmory.${mainDomain}";
  # The misspelling and the old Audiobookshelf names, redirected so OIDC
  # only needs one callback.
  redirectHosts = map (name: "${name}.${mainDomain}") [
    "grimory"
    "books"
    "audiobooks"
  ];
  mainUser = config.mainUser.username;

  port = 6060;
  cfg = config.services.grimmory;
  # On the data disk, covered by the /mnt/data/srv restic backup.
  stateDir = "/mnt/data/srv/grimmory";
  booksDir = "/mnt/data/books";
  audiobooksDir = "/mnt/data/audiobooks";
in
{
  sops.secrets."grimmory/db-password" = config.sops.mkHostSecret { };

  systemd.tmpfiles.rules = [
    "d ${stateDir} 0750 ${cfg.user} ${cfg.group} - -"
    "d ${stateDir}/bookdrop 0750 ${cfg.user} ${cfg.group} - -"
    # Owned by the main user, who also runs Shelfmark, like the ebooks.
    "d ${audiobooksDir} 2775 ${mainUser} ${config.users.users.${mainUser}.group} - -"
  ]
  # The libraries are shared with the arr stack; grant write access
  # (uploads) by ACL instead of taking over owner and group.
  ++ map (dir: "A+ ${dir} - - - - user:${cfg.user}:rwx,default:user:${cfg.user}:rwx") [
    booksDir
    audiobooksDir
  ];

  services = {
    grimmory = {
      enable = true;
      host = "127.0.0.1";
      inherit port stateDir booksDir;
      bookdropDir = "${stateDir}/bookdrop";
      domain = hostName;
      database.passwordFile = config.sops.secrets."grimmory/db-password".path;
      nginx = {
        enable = true;
        virtualHost = {
          enableACME = true;
          forceSSL = true;
          extraConfig = ''
            # Book uploads.
            client_max_body_size 2G;
            # Kobo sync responses carry large headers.
            proxy_buffer_size 128k;
            proxy_buffers 4 256k;
            proxy_busy_buffers_size 256k;
          '';
        };
      };
    };

    # MariaDB lives on the root disk; a daily dump lands on the data disk
    # for the restic backup. Not below stateDir: the mysqlbackup user cannot
    # enter it. The module creates the directory.
    mysqlBackup = {
      enable = true;
      databases = [ cfg.database.name ];
      location = "/mnt/data/srv/mysql-backups";
    };

    nginx.virtualHosts.${builtins.head redirectHosts} = {
      serverAliases = builtins.tail redirectHosts;
      enableACME = true;
      forceSSL = true;
      globalRedirect = hostName;
    };

    monit.checks.grimmory = {
      type = "host";
      address = "127.0.0.1";
      group = "services";
      restartUnit = "grimmory.service";
      conditions = ''
        if failed
          port ${toString port}
          protocol http
          request "/login"
          with timeout 15 seconds
          for 3 cycles
        then restart
        if 3 restarts within 15 cycles then alert
      '';
    };
  };

  systemd.services.grimmory = {
    unitConfig.RequiresMountsFor = [ "/mnt/data" ];
    # Grimmory looks these up in PATH (KEPUB conversion for Kobo sync,
    # audiobook probing); the nixpkgs wrapper does not provide them.
    path = [
      pkgs.ffmpeg-headless
      pkgs.kepubify
    ];
  };
}
