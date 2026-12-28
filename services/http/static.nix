{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Hanken Grotesk (OFL), served from here instead of a font CDN.
  listingFont = pkgs.fetchurl {
    url = "https://cdn.jsdelivr.net/npm/@fontsource-variable/hanken-grotesk@5.2.8/files/hanken-grotesk-latin-wght-normal.woff2";
    hash = "sha256-6SAe3fHUHQtiJTKV2GnOPPZXaPcQK3l/Asf4yHa0qdU=";
  };
in
lib.mkMerge [
  {
    # Fix permissions after UID changes (e.g., after reinstall)
    systemd.tmpfiles.rules = lib.mkIf config.services.http-static.enableDefaultSites (
      let
        user = config.users.users.github-actions.name;
        inherit (config.services.nginx) group;
      in
      [
        # Fix ISO/IMG directory ownership (readable by nginx). CI only uploads
        # images; ISOs have their own upload account.
        "Z /mnt/data/blobs/iso 0750 root ${group} - -"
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
          sso = {
            enable = true;
          };
          locations = {
            "/" = {
              sso = false;
              extraConfig = ''
                fancyindex on;
                fancyindex_css_href /fancyindex.css;
                fancyindex_header ${./static/fancyindex-header.html} local;
                fancyindex_footer ${./static/fancyindex-footer.html} local;
                fancyindex_show_path off;
                fancyindex_exact_size off;
                fancyindex_localtime on;
              '';
            };

            "= /favicon.svg" = {
              alias = ./static/favicon.svg;
              sso = false;
            };
            "= /fancyindex.css" = {
              alias = ./static/fancyindex.css;
              sso = false;
              # Listings and assets change together: revalidate, never guess.
              extraConfig = "expires -1;";
            };
            "= /fancyindex.js" = {
              alias = ./static/fancyindex.js;
              sso = false;
              # Listings and assets change together: revalidate, never guess.
              extraConfig = "expires -1;";
            };

            "= /fancyindex.woff2" = {
              alias = listingFont;
              sso = false;
              extraConfig = "expires 30d;";
            };

            "/private/" = {
              # Browsers sign in through Kanidm; download clients that cannot
              # complete an interactive login use Basic Auth instead.
              sso = false;
              extraConfig = ''
                fancyindex on;
                fancyindex_css_href /fancyindex.css;
                fancyindex_header ${./static/fancyindex-header.html} local;
                fancyindex_footer ${./static/fancyindex-footer.html} local;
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
