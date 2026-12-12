{
  config,
  lib,
  pkgs,
  ...
}:
let
  nextcloudPort = 63982;
  nextcloudConfigDir = "/var/lib/nextcloud/native";
  nextcloudDataDir = "/srv/nextcloud/data/nextcloud";
  domain = config.domains.main;
  primaryHost = "c.${domain}";
  hostnames = [
    primaryHost
    "nextcloud.${domain}"
    "c.${config.networking.hostName}.${domain}"
    "nextcloud.${config.networking.hostName}.${domain}"
  ];
  serverAliases = lib.remove primaryHost hostnames;
  wildcardCert = "wildcard.${domain}";
  phpPackage = pkgs.php84.withExtensions (
    { all, ... }: with all;
    [
      bcmath
      calendar
      curl
      ctype
      dom
      exif
      fileinfo
      filter
      ftp
      gd
      gettext
      gmp
      iconv
      intl
      ldap
      mbstring
      mysqli
      mysqlnd
      openssl
      pcntl
      pdo
      pdo_mysql
      pdo_odbc
      pdo_pgsql
      pdo_sqlite
      pgsql
      posix
      readline
      session
      simplexml
      sockets
      soap
      sodium
      sysvsem
      sqlite3
      tokenizer
      xmlreader
      xmlwriter
      zip
      zlib
      opcache
    ]
  );
in
{
  # The existing Compose data tree is owned by numeric GID 1000. Give that
  # group a system name and add it as a supplementary group for the upstream
  # NixOS service user; the service itself remains nextcloud:nextcloud.
  users.groups.nextcloud-data.gid = 1000;
  users.users.nextcloud.extraGroups = [ "nextcloud-data" ];

  systemd.tmpfiles.rules = [
    "d ${nextcloudConfigDir} 0750 nextcloud nextcloud - -"
    "z ${nextcloudConfigDir} 0750 nextcloud nextcloud - -"
    "d ${nextcloudConfigDir}/config 0750 nextcloud nextcloud - -"
    "z ${nextcloudConfigDir}/config 0750 nextcloud nextcloud - -"
    "z ${nextcloudConfigDir}/config/config.php 0640 nextcloud nextcloud - -"
    "d /var/lib/nextcloud/store-apps 0750 nextcloud nextcloud - -"
    "Z /var/lib/nextcloud/store-apps - nextcloud nextcloud - -"
  ];

  services = {
    nextcloud = {
      enable = true;
      hostName = primaryHost;
      https = true;
      datadir = nextcloudConfigDir;
      package = pkgs.nextcloud35;
      inherit phpPackage;
      phpOptions = {
        # Keep PHP session upload progress disabled as defense in depth.
        "session.upload_progress.enabled" = lib.mkForce "Off";
      };
      fastcgiTimeout = 3600;
      database.createLocally = true;
      config = {
        dbtype = "pgsql";
        dbname = "nextcloud";
        dbuser = "nextcloud";
      };
      settings = {
        datadirectory = nextcloudDataDir;
        dbpassword = null;
        trusted_domains = [
          primaryHost
          "cloud.${domain}"
          "nextcloud.${domain}"
          "nc.${domain}"
          "c.${config.networking.hostName}.${domain}"
          "nextcloud.${config.networking.hostName}.${domain}"
        ];
        trusted_proxies = [
          "127.0.0.0/8"
          "100.64.0.0/10"
        ];
        "overwrite.cli.url" = "https://${primaryHost}";
        default_phone_region = "DE";
        loglevel = 0;
      };
      extraApps = {
        inherit (pkgs.nextcloud35Packages.apps)
          calendar
          contacts
          integration_paperless
          notes
          user_oidc
          ;
      };
      appstoreEnable = true;
    };

    nginx.virtualHosts.${primaryHost} = {
      inherit serverAliases;
      forceSSL = true;
      useACMEHost = wildcardCert;
      listen = [
        {
          addr = "0.0.0.0";
          port = 80;
        }
        {
          addr = "[::0]";
          port = 80;
        }
        {
          addr = "0.0.0.0";
          port = 443;
          ssl = true;
        }
        {
          addr = "[::0]";
          port = 443;
          ssl = true;
        }
        {
          addr = "127.0.0.1";
          port = nextcloudPort;
          ssl = true;
        }
      ];
    };

    monit.checks = {
      nextcloud = {
        type = "host";
        address = "127.0.0.1";
        group = "services";
        restartUnit = "phpfpm-nextcloud.service";
        conditions = ''
          if failed
            port ${toString nextcloudPort}
            protocol https
            request "/status.php"
            with timeout 15 seconds
            for 3 cycles
          then restart
          if 5 restarts within 10 cycles then alert
        '';
      };
    };
  };

  sops.secrets."nextcloud/oidc-client-secret" = config.sops.mkHostSecret { owner = "nextcloud"; };

  systemd.services =
    lib.genAttrs
      [
        "nextcloud-setup"
        "nextcloud-cron"
        "nextcloud-update-db"
        "phpfpm-nextcloud"
      ]
      (_: {
        requires = [ "mnt-data.mount" ];
        after = [ "mnt-data.mount" ];
      })
    // {
      # Each provider uses the same UID mapping so existing accounts keep
      # their files and shares during the migration.
      nextcloud-oidc-provider = {
        description = "Configure OIDC providers for Nextcloud";
        wantedBy = [ "multi-user.target" ];
        after = [
          "nextcloud-setup.service"
          "kanidm.service"
        ];
        wants = [ "kanidm.service" ];
        requires = [ "nextcloud-setup.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = "nextcloud";
        };
        script = ''
          ${config.services.nextcloud.occ}/bin/nextcloud-occ user_oidc:provider Authelia \
            --clientid=nextcloud \
            --clientsecret="$(< ${config.sops.secrets."nextcloud/oidc-client-secret".path})" \
            --discoveryuri=https://auth.${domain}/.well-known/openid-configuration \
            --scope="openid email profile groups" \
            --unique-uid=0 \
            --mapping-uid=preferred_username \
            --mapping-display-name=name \
            --mapping-email=email \
            --check-bearer=0 \
            --send-id-token-hint=1
          ${config.services.nextcloud.occ}/bin/nextcloud-occ user_oidc:provider Kanidm \
            --clientid=nextcloud \
            --clientsecret="$(< ${config.sops.secrets."nextcloud/oidc-client-secret".path})" \
            --discoveryuri=${config.services.kanidm.server.settings.origin}/oauth2/openid/nextcloud/.well-known/openid-configuration \
            --scope="openid email profile groups_name" \
            --unique-uid=0 \
            --mapping-uid=preferred_username \
            --mapping-display-name=name \
            --mapping-email=email \
            --check-bearer=0 \
            --send-id-token-hint=1
        '';
      };
    };
}
