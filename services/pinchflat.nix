{
  config,
  pkgs,
  ...
}:
let
  pinchflatDomain = "pinchflat.${config.domains.main}";
  pinchflatPort = 28945;
  pinchflatUser = "pinchflat";
  pinchflatGroup = pinchflatUser;
  pinchflatMediaDir = "/mnt/data/srv/pinchflat/data";
  cookiesDir = "/srv/yt-dlp";
  pinchflatExtrasDir = "/var/lib/pinchflat/extras";
  pinchflatYtDlpConfigDir = "${pinchflatExtrasDir}/yt-dlp-configs";
  pinchflatYtDlpProxy = "socks5h://turris.${config.domains.netbird}:1081";
in
{
  environment.etc."pinchflat/yt-dlp-configs/base-config.txt".text = ''
    --proxy ${pinchflatYtDlpProxy}
  '';

  sops.secrets."pinchflat/env" = config.sops.mkHostSecret {
    owner = pinchflatUser;
    group = pinchflatGroup;
    mode = "0400";
    restartUnits = [ "pinchflat.service" ];
  };

  systemd.tmpfiles.rules = [
    "d ${pinchflatMediaDir} 0750 ${pinchflatUser} ${pinchflatGroup} -"
    "d ${cookiesDir} 0750 root ${pinchflatGroup} -"
    "d ${pinchflatExtrasDir} 0750 ${pinchflatUser} ${pinchflatGroup} -"
    "d ${pinchflatYtDlpConfigDir} 0750 ${pinchflatUser} ${pinchflatGroup} -"
    "L+ ${pinchflatExtrasDir}/cookies.txt - - - - ${cookiesDir}/cookies.txt"
    "L+ ${pinchflatYtDlpConfigDir}/base-config.txt - - - - /etc/pinchflat/yt-dlp-configs/base-config.txt"
  ];

  services = {
    pinchflat = {
      enable = true;
      package = pkgs.pinchflat-ngx;
      user = pinchflatUser;
      group = pinchflatGroup;
      port = pinchflatPort;
      openFirewall = false;
      mediaDir = pinchflatMediaDir;
      secretsFile = config.sops.secrets."pinchflat/env".path;
      logLevel = "info";
      extraConfig = {
        YT_DLP_WORKER_CONCURRENCY = 2;
      };
    };

    nginx.virtualHosts."${pinchflatDomain}" = {
      enableACME = true;
      forceSSL = true;
      authelia = {
        enable = true;
        provider = "kanidm";
        kanidmMeshBypass = true;
      };
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString pinchflatPort}";
        proxyWebsockets = true;
        recommendedProxySettings = true;
      };
      locations."~* (^/sources/[^/]+/feed(_image)?|^/media/[^/]+/(stream|episode_image))(\\.[a-zA-Z0-9]+)?$" =
        {
          # Podcast feeds and media stay reachable for podcast apps.
          authelia = false;
          proxyPass = "http://127.0.0.1:${toString pinchflatPort}";
          proxyWebsockets = true;
          recommendedProxySettings = true;
        };
    };

    monit.checks = {
      pinchflat = {
        type = "host";
        address = "127.0.0.1";
        group = "services";
        restartUnit = "pinchflat.service";
        conditions = ''
          if failed
            port ${toString pinchflatPort}
            protocol http
            with timeout 15 seconds
            for 3 cycles
          then restart
          if 3 restarts within 15 cycles then alert
        '';
      };
    };
  };
}
