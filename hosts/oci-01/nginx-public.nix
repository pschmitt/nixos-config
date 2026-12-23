{ config, lib, ... }:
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
      listen = lib.mkForce publicListen;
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
        (vhost.forceSSL || vhost.onlySSL || vhost.addSSL)
        && (vhost.listen == [ ] || lib.any (listen: listen.port == 443) vhost.listen);
      clashing = lib.attrNames (lib.filterAttrs (_: takes443) config.services.nginx.virtualHosts);
    in
    [
      {
        assertion = clashing == [ ];
        message = ":443 belongs to the stream proxy on oci-01; set listen = publicListen (hosts/oci-01/nginx-public.nix) for: ${lib.concatStringsSep ", " clashing}";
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

    virtualHosts = {
      # services/http/{static-sites,home-assistant,adbhub,maoline,postamt,print-scan,tmux-harness-web}.nix, services/kanidm: :443 belongs
      # to the stream proxy above.
      "id.${mainDomain}".listen = lib.mkForce publicListen;
      "sso.${mainDomain}".listen = lib.mkForce publicListen;
      "hass.${mainDomain}".listen = lib.mkForce publicListen;
      "hass.ber.schmi.tt".listen = lib.mkForce publicListen;
      "hass.dieppe.schmi.tt".listen = lib.mkForce publicListen;
      "adb.${mainDomain}".listen = lib.mkForce publicListen;
      "mao.${mainDomain}".listen = lib.mkForce publicListen;
      "gh.pschmitt.dev".listen = lib.mkForce publicListen;
      "github.pschmitt.dev".listen = lib.mkForce publicListen;
      "p.${mainDomain}".listen = lib.mkForce publicListen;
      "p.schmi.tt".listen = lib.mkForce publicListen;
      "philipp.schmi.tt".listen = lib.mkForce publicListen;
      "postamt.${mainDomain}".listen = lib.mkForce publicListen;
      "print.${mainDomain}".listen = lib.mkForce publicListen;
      "pschmitt.dev".listen = lib.mkForce publicListen;
      "schmitt.co".listen = lib.mkForce publicListen;
      "tmux.${mainDomain}".listen = lib.mkForce publicListen;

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
        listen = lib.mkForce publicListen;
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
        listen = lib.mkForce publicListen;
        useACMEHost = "oci-01-brkn-lol";
        forceSSL = true;
        locations."/".return = "410";
      };
    };
  };

  services.monit.checks = {
    oci-01-public-https = {
      type = "host";
      address = "127.0.0.1";
      group = [
        "nginx"
        "services"
      ];
      conditions = ''
        if failed
          port 8443
          protocol https
          with hostheader "pschmitt.dev"
          request "/"
          with timeout 15 seconds
        for 3 cycles
        then alert
      '';
    };
  };
}
