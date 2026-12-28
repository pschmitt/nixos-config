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

  sops = {
    secrets."pinchflat/env" = config.sops.mkHostSecret {
      owner = pinchflatUser;
      group = pinchflatGroup;
      mode = "0400";
      restartUnits = [ "pinchflat.service" ];
    };
    templates."pinchflat-oidc.env" = {
      content = ''
        OIDC_CLIENT_SECRET=${config.sops.placeholder."pinchflat/oidc-client-secret"}
      '';
      owner = pinchflatUser;
      group = pinchflatGroup;
      mode = "0400";
      restartUnits = [ "pinchflat.service" ];
    };
  };

  systemd = {
    services.pinchflat.serviceConfig.EnvironmentFile = [
      config.sops.templates."pinchflat-oidc.env".path
    ];
    tmpfiles.rules = [
      "d ${pinchflatMediaDir} 0750 ${pinchflatUser} ${pinchflatGroup} -"
      "d ${cookiesDir} 0750 root ${pinchflatGroup} -"
      "d ${pinchflatExtrasDir} 0750 ${pinchflatUser} ${pinchflatGroup} -"
      "d ${pinchflatYtDlpConfigDir} 0750 ${pinchflatUser} ${pinchflatGroup} -"
      "L+ ${pinchflatExtrasDir}/cookies.txt - - - - ${cookiesDir}/cookies.txt"
      "L+ ${pinchflatYtDlpConfigDir}/base-config.txt - - - - /etc/pinchflat/yt-dlp-configs/base-config.txt"
    ];
  };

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
        OIDC_ISSUER = "${config.services.kanidm.server.settings.origin}/oauth2/openid/pinchflat";
        OIDC_CLIENT_ID = "pinchflat";
        OIDC_PROVIDER_NAME = "Kanidm";
        OIDC_REDIRECT_URI = "https://${pinchflatDomain}/auth/oidc/callback";
        OIDC_SCOPES = "openid profile email";
      };
    };

    nginx.virtualHosts."${pinchflatDomain}" = {
      enableACME = true;
      forceSSL = true;
      locations."/" = {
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
