{
  config,
  lib,
  inputs,
  pkgs,
  ...
}:

lib.mkMerge [
  {
    # Fix permissions after UID changes (e.g., after reinstall)
    systemd.tmpfiles.rules = lib.mkIf config.services.http-static.enableDefaultSites (
      let
        user = config.users.users.github-actions.name;
        inherit (config.services.nginx) group;
      in
      [
        # Fix ISO/IMG upload directory ownership (readable by nginx)
        "Z /mnt/data/blobs/iso 0750 ${user} ${group} - -"
        "Z /mnt/data/blobs/img 0750 ${user} ${group} - -"
        # Fix Android APK directory ownership (readable by nginx)
        "Z /mnt/data/blobs/android 0755 pschmitt ${group} - -"
      ]
    );

    services.nginx.virtualHosts = lib.mkMerge [
      (lib.mkIf config.services.http-static.enableDefaultSites {
        "blobs.${config.domains.main}" = {
          enableACME = true;
          forceSSL = false; # disabled on purpose!
          addSSL = true; # required to actually response on https requests
          root = "/mnt/data/blobs";
          # Only /private/ is gated (by hand below); everything else is public.
          authelia = {
            enable = true;
            kanidmGroup = "sso-admins";
          };
          locations = {
            "/" = {
              authelia = false;
              extraConfig = ''
                fancyindex on;
                fancyindex_css_href /fancyindex.css;
                fancyindex_header ${./http-static/fancyindex-header.html} local;
                fancyindex_footer ${./http-static/fancyindex-footer.html} local;
                fancyindex_show_path off;
                fancyindex_exact_size off;
                fancyindex_localtime on;
              '';
            };

            "= /favicon.svg" = {
              alias = ./http-static/favicon.svg;
              authelia = false;
            };
            "= /fancyindex.css" = {
              alias = ./http-static/fancyindex.css;
              authelia = false;
            };
            "= /fancyindex.js" = {
              alias = ./http-static/fancyindex.js;
              authelia = false;
            };

            "/private/" = {
              # Browsers sign in through Kanidm; download clients that cannot
              # complete an interactive login use Basic Auth instead.
              authelia = false;
              extraConfig = ''
                fancyindex on;
                fancyindex_css_href /fancyindex.css;
                fancyindex_header ${./http-static/fancyindex-header.html} local;
                fancyindex_footer ${./http-static/fancyindex-footer.html} local;
                fancyindex_show_path off;
                fancyindex_exact_size off;
                fancyindex_localtime on;

                satisfy any;
                auth_basic "Private blob downloads";
                auth_basic_user_file ${config.sops.secrets."http-static/blobs-htpasswd".path};
                auth_request /internal/kanidm/auth;

                set $blobs_basic_request 0;
                if ($http_authorization != "") {
                  set $blobs_basic_request 1;
                }
                error_page 401 = @blobs401;
              '';
            };

            "@blobs401".extraConfig = ''
              if ($blobs_basic_request = 1) {
                return 401;
              }
              rewrite ^ /internal/kanidm/sign-in? last;
            '';

          };
        };

        "p.${config.domains.main}" = {
          enableACME = true;
          forceSSL = true;
          locations."/" = {
            root = inputs.pschmitt-dev.packages.${pkgs.stdenv.hostPlatform.system}.default;
          };
        };
      })
      config.services.http-static.extraVirtualHosts
    ];

    services.monit.checks.http-static-blobs = {
      enable = config.services.http-static.enableDefaultSites;
      type = "host";
      address = "blobs.${config.domains.main}";
      group = [
        "nginx"
        "services"
      ];
      conditions = ''
        if failed
          port 443
          protocol https
          with timeout 15 seconds
        then alert
      '';
    };
  }

]
