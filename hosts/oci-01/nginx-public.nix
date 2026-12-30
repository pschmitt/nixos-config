{
  config,
  lib,
  pkgs,
  ...
}:
let
  mainDomain = config.domains.main;
  mailHost = "mail.${mainDomain}";
  mailAlias = "mail.pschmitt.dev";
  publicListen = [
    {
      addr = "0.0.0.0";
      port = 80;
      ssl = false;
    }
    {
      addr = "[::]";
      port = 80;
      ssl = false;
    }
    {
      addr = "127.0.0.1";
      port = 8443;
      ssl = true;
    }
  ];

  publicProxy =
    {
      cert,
      backend,
      aliases ? [ ],
      extraConfig ? "",
      serverExtraConfig ? "",
      extraLocations ? { },
      proxyHost ? "$host",
      websockets ? false,
    }:
    {
      serverAliases = aliases;
      useACMEHost = cert;
      forceSSL = true;
      extraConfig = serverExtraConfig;
      locations = {
        "/" = {
          proxyPass = backend;
          proxyWebsockets = websockets;
          recommendedProxySettings = false;
          extraConfig = ''
            proxy_set_header Host ${proxyHost};
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto https;
            proxy_set_header X-Forwarded-Host $host;
            ${extraConfig}
          '';
        };
      }
      // extraLocations;
    };

  brknHosts = [
    mainDomain
    "oci-yum.${mainDomain}"
    "traefik.${mainDomain}"
  ];
  mailHosts = [
    mailHost
    mailAlias
    "stalwart.${mainDomain}"
    "autoconfig.${mainDomain}"
    "autodiscover.${mainDomain}"
    "autoconfig.pschmitt.dev"
    "autodiscover.pschmitt.dev"
  ];
in
{
  # nginx only notices the clash when it starts, and then serves nothing.
  assertions =
    let
      takes443 =
        vhost:
        let
          effectiveListen = if vhost.listen != [ ] then vhost.listen else config.services.nginx.defaultListen;
        in
        (vhost.forceSSL || vhost.onlySSL || vhost.addSSL)
        && (effectiveListen == [ ] || lib.any (listen: (listen.port or null) == 443) effectiveListen);
      clashing = lib.attrNames (lib.filterAttrs (_: takes443) config.services.nginx.virtualHosts);
    in
    [
      {
        assertion = clashing == [ ];
        message = ":443 belongs to the stream proxy on oci-01; avoid binding :443 (defaultListen is publicListen in hosts/oci-01/nginx-public.nix) for: ${lib.concatStringsSep ", " clashing}";
      }
    ];

  systemd.services.nginx = {
    wants = [ "stalwart-network-config.service" ];
    after = [ "stalwart-network-config.service" ];
  };

  security.acme.certs = {
    "oci-01-brkn-lol" = {
      domain = mainDomain;
      extraDomainNames = lib.remove mainDomain brknHosts;
      group = "nginx";
    };
    "oci-01-mail" = {
      domain = mailHost;
      extraDomainNames = lib.remove mailHost mailHosts;
      group = "nginx";
    };
    "oci-01-schmi-tt" = {
      domain = "schmi.tt";
      extraDomainNames = [
        "*.schmi.tt"
        "*.ber.schmi.tt"
        "*.dieppe.schmi.tt"
      ];
      group = "nginx";
    };
    "oci-01-schmitt-co" = {
      domain = "schmitt.co";
      extraDomainNames = [ "*.schmitt.co" ];
      group = "nginx";
    };
  };

  services.nginx = {
    appendHttpConfig = ''
      map $http_origin $bulwark_cors_origin {
        default "";
        "https://${mailHost}" $http_origin;
        "https://${mailAlias}" $http_origin;
      }
      map $bulwark_cors_origin $bulwark_cors_headers {
        "" "";
        default $http_access_control_request_headers;
      }
    '';
    proxyResolveWhileRunning = true;
    resolver = {
      addresses = [ "127.0.0.53" ];
      valid = "30s";
    };

    streamConfig = ''
      map $ssl_preread_protocol $oci_01_public_backend {
        default 127.0.0.1:8443;
        "" 127.0.0.1:22887;
      }

      server {
        listen 443;
        listen [::]:443;
        proxy_pass $oci_01_public_backend;
        proxy_timeout 1h;
        ssl_preread on;
      }
    '';

    # :443 belongs to the stream proxy below; every vhost without an explicit
    # `listen` (i.e. all public vhosts; lb-* vhosts set their own backend port)
    # serves HTTP on :80 and TLS behind the stream proxy on 127.0.0.1:8443.
    defaultListen = publicListen;
    rejectUnknownHosts = true;

    virtualHosts = {
      "${mailHost}" = publicProxy {
        cert = "oci-01-mail";
        aliases = [ mailAlias ];
        backend = "http://127.0.0.1:${toString config.services.bulwark.port}";
        extraConfig = ''
          proxy_buffering off;
          client_max_body_size 25M;
        '';
      };

      "autoconfig.schmitt.co" = {
        useACMEHost = "oci-01-schmitt-co";
        forceSSL = true;
      };

      "stalwart.${mainDomain}" = publicProxy {
        cert = "oci-01-mail";
        backend = "http://127.0.0.1:8080";
        extraConfig = ''
          # Stalwart sends its own CORS headers on JMAP discovery preflights.
          proxy_hide_header Access-Control-Allow-Origin;
          proxy_hide_header Access-Control-Allow-Headers;
          proxy_hide_header Access-Control-Allow-Methods;
          add_header Access-Control-Allow-Origin $bulwark_cors_origin always;
          add_header Access-Control-Allow-Headers $bulwark_cors_headers always;
          add_header Access-Control-Allow-Methods "GET, HEAD, POST, OPTIONS, PROPFIND, REPORT, PUT, MKCOL, MOVE, COPY, DELETE, PROPPATCH" always;
          add_header Vary Origin always;
        '';
        aliases = [
          "autoconfig.${mainDomain}"
          "autodiscover.${mainDomain}"
          "autoconfig.pschmitt.dev"
          "autodiscover.pschmitt.dev"
        ];
      };

      "oci-yum.${mainDomain}" = publicProxy {
        cert = "oci-01-brkn-lol";
        backend = "https://yum.eu-frankfurt-1.oci.oraclecloud.com";
        proxyHost = "yum.eu-frankfurt-1.oci.oraclecloud.com";
        extraConfig = ''
          proxy_ssl_server_name on;
          proxy_ssl_name yum.eu-frankfurt-1.oci.oraclecloud.com;
          proxy_set_header Accept-Encoding "";
          sub_filter 'yum-eu-frankfurt-1.oracle.com' 'oci-yum.${mainDomain}';
          sub_filter_once off;
        '';
      };

      "traefik.${mainDomain}" = {
        useACMEHost = "oci-01-brkn-lol";
        forceSSL = true;
        locations."/".return = "410";
      };
    };
  };

  services.monit.checks = {
    # By name (SNI), through the stream proxy: a bare IP is refused by
    # rejectUnknownHosts, and Monit's own HTTPS test cannot send another name.
    oci-01-public-https = {
      type = "program";
      path = "${lib.getExe pkgs.curl} --silent --fail --output /dev/null --max-time 15 --resolve pschmitt.dev:443:127.0.0.1 https://pschmitt.dev/";
      group = [
        "nginx"
        "services"
      ];
      conditions = ''
        if status > 0 for 3 cycles then alert
      '';
    };
  };
}
