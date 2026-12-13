{
  config,
  lib,
  ...
}:
{
  config = {
    sops.secrets."nginx/ha_ingress_key" = {
      owner = config.services.nginx.user;
    };
    # HA's ingress integration proxies these apps server-side and attaches a
    # shared Bearer token (set via the ingress `headers:` config). nginx skips
    # the SSO gate when that token is present. The HA *proxy* (not the browser) sends
    # the header, so this works in the HA mobile app too (same-origin iframe, no
    # cookie/WebView dependency).
    sops.templates."nginx/ha-ingress-bypass.conf" = {
      owner = config.services.nginx.user;
      content = ''
        map $http_authorization $sso_ha_bypass {
          "Bearer ${config.sops.placeholder."nginx/ha_ingress_key"}" 1;
          default                                                      0;
        }
        # The header and secret names keep the old service name: they are shared
        # with clients (alles) and the encrypted secrets file.
        map $http_x_authelia_bypass $sso_force_header_bypass {
          ${lib.optionalString (builtins.hasAttr "authelia/forceBypassHeader" config.sops.secrets) ''
            "${config.sops.placeholder."authelia/forceBypassHeader"}" 1;
          ''}
          default 0;
        }
      '';
    };

    # The bypass map key (the ~120-char ha_ingress_key) exceeds nginx's default
    # map_hash_bucket_size and fails to build the map hash ("could not build
    # map_hash"). This option emits map_hash_bucket_size *before* the generated
    # maps (e.g. $http_upgrade); setting it via appendHttpConfig lands it after
    # those maps, which nginx rejects as a duplicate.
    services.nginx = {
      mapHashBucketSize = 256;

      appendHttpConfig = lib.mkAfter ''
        include ${config.sops.templates."nginx/ha-ingress-bypass.conf".path};
      '';

      # Vhosts with sso.enable default to using these maps.
      sso.bypassMaps = true;
    };
  };
}
