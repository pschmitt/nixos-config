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

  listing = ''
    fancyindex on;
    fancyindex_css_href /fancyindex.css;
    fancyindex_header ${./static/fancyindex-header.html} local;
    fancyindex_footer ${./static/fancyindex-footer.html} local;
    fancyindex_show_path off;
    fancyindex_exact_size off;
    fancyindex_localtime on;
  '';
in
{
  imports = [ ./blobs-auth.nix ];

  config = {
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
          # Only /private/ needs a sign-in (./blobs-auth.nix).
          locations = {
            "/".extraConfig = listing;

            "= /favicon.svg" = {
              alias = ./static/favicon.svg;
            };
            "= /fancyindex.css" = {
              alias = ./static/fancyindex.css;
              # Listings and assets change together: revalidate, never guess.
              extraConfig = "expires -1;";
            };
            "= /fancyindex.js" = {
              alias = ./static/fancyindex.js;
              # Listings and assets change together: revalidate, never guess.
              extraConfig = "expires -1;";
            };

            "= /fancyindex.woff2" = {
              alias = listingFont;
              extraConfig = "expires 30d;";
            };

            "/private/".extraConfig = listing;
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
  };
}
