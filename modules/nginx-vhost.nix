# Repo-wide extensions of services.nginx.virtualHosts:
#
# - acmeRoot defaults to null: every certificate is issued via DNS-01
#   (security.acme.defaults in services/http.nix), never via the HTTP-01
#   webroot. https://github.com/NixOS/nixpkgs/issues/210807
#
# - sso.enable puts the vhost behind the Kanidm SSO gate (oauth2-proxy at
#   sso.<main domain>, nginx auth_request). It adds the internal auth
#   endpoints to the server block and the auth_request directives to every
#   location; a location opts out with `sso = false`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    concatStringsSep
    literalExpression
    mkBefore
    mkDefault
    mkEnableOption
    mkIf
    mkOption
    optionalString
    types
    ;

  cfg = config.services.nginx.sso;
  ssoPolicy = config.services.sso;
  inherit (config.domains) main mesh;
  kanidmProxy = "sso.${config.domains.main}";
  trustedNetworks = import ../services/auth-proxy-trusted-networks.nix;

  kanidmLocationSnippet = ''
    auth_request /internal/kanidm/auth;
    auth_request_set $user $upstream_http_x_auth_request_preferred_username;
    auth_request_set $groups $upstream_http_x_auth_request_groups;
    auth_request_set $email $upstream_http_x_auth_request_email;
    proxy_set_header Remote-User $user;
    proxy_set_header Remote-Groups $groups;
    proxy_set_header Remote-Email $email;
    proxy_set_header Remote-Name $user;
    error_page 401 = /internal/kanidm/sign-in?;
  '';

  bypassSnippet = a: ''
    ${optionalString a.apiKeyBypass ''
      # The application validates this header.
      if ($http_x_api_key) {
        return 200;
      }
    ''}
    ${optionalString a.haIngressBypass ''
      if ($sso_ha_bypass = "1") {
        return 200;
      }
    ''}
    ${optionalString a.forceHeaderBypass ''
      if ($sso_force_header_bypass = "1") {
        return 200;
      }
    ''}
  '';

  kanidmProxyHeaders = ''
    internal;
    proxy_pass_request_body off;
    proxy_set_header Content-Length "";
    proxy_set_header Authorization "";
    proxy_set_header Host ${kanidmProxy};
    proxy_set_header X-Forwarded-Host ${kanidmProxy};
    proxy_set_header X-Forwarded-Proto https;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_ssl_server_name on;
    proxy_ssl_name ${kanidmProxy};
    proxy_ssl_verify on;
    proxy_ssl_verify_depth 4;
    proxy_ssl_trusted_certificate ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt;
  '';

  kanidmServerSnippet = a: ''
    location = /internal/kanidm/auth {
      ${bypassSnippet a}
      ${optionalString a.kanidmMeshBypass ''
        if ($kanidm_mesh_client = "1") {
          return 200;
        }
      ''}
      ${kanidmProxyHeaders}
      proxy_pass https://${kanidmProxy}/oauth2/auth${
        optionalString (a.kanidmGroup != null) "?allowed_groups=${a.kanidmGroup}"
      };
    }

    location = /internal/kanidm/sign-in {
      ${kanidmProxyHeaders}
      proxy_method GET;
      proxy_set_header X-Auth-Request-Redirect https://$host$request_uri;
      proxy_pass https://${kanidmProxy}/oauth2/start;
    }
  '';

  locationModule =
    vhost:
    { config, ... }:
    {
      options.sso = mkOption {
        type = types.bool;
        default = vhost.sso.enable;
        defaultText = literalExpression "sso.enable of the virtual host";
        description = "Whether this location requires the SSO gate.";
      };

      config.extraConfig = mkIf config.sso (mkBefore kanidmLocationSnippet);
    };

  vhostModule =
    { name, config, ... }:
    let
      domain = if config.serverName != null then config.serverName else name;
      # Same reach as the old network bypass: one label below the main
      # domain, or any mesh name, minus domains that always need a login.
      meshBypassDefault =
        (
          builtins.match "[^.]+\\.${lib.escapeRegex main}" domain != null
          || lib.any (d: lib.hasSuffix ".${d}" domain) mesh
        )
        && !(lib.elem domain ssoPolicy.extraAuthenticatedDomains);
    in
    {
      options = {
        sso = {
          enable = mkEnableOption "the Kanidm SSO gate (nginx auth_request) for this virtual host";
          provider = mkOption {
            type = types.enum [ "kanidm" ];
            default = "kanidm";
            description = "Identity provider for this virtual host's auth_request gate.";
          };
          kanidmMeshBypass = mkOption {
            type = types.bool;
            default = meshBypassDefault;
            defaultText = literalExpression "true for one-label main-domain and mesh names not listed in services.sso.extraAuthenticatedDomains";
            description = "Skip the Kanidm gate for clients on the trusted mesh and local networks.";
          };
          kanidmGroup = mkOption {
            type = types.nullOr (types.strMatching "[a-zA-Z0-9._-]+");
            default = "admins";
            description = ''
              Kanidm group required on this virtual host. Defaults to the
              owner-only `admins` group, so a new site is closed to everyone
              else until it names a group; null admits every Kanidm person.
            '';
          };

          displayName = mkOption {
            type = types.nullOr types.str;
            default = null;
            example = "Glance";
            description = ''
              Name of the app on the oauth2-proxy portal. Defaults to the
              host name's first label.
            '';
          };

          haIngressBypass = mkOption {
            type = types.bool;
            default = cfg.bypassMaps;
            defaultText = literalExpression "config.services.nginx.sso.bypassMaps";
            description = ''
              Skip the SSO gate for Home Assistant's ingress proxy ($sso_ha_bypass).
              Requires the maps from services/sso-nginx-bypass.nix; nginx
              refuses to start on an unknown variable otherwise.
            '';
          };

          forceHeaderBypass = mkOption {
            type = types.bool;
            default = config.sso.haIngressBypass;
            defaultText = literalExpression "sso.haIngressBypass";
            description = ''
              Skip the SSO gate for callers presenting the host's secret bypass header
              ($sso_force_header_bypass, same map module as haIngressBypass).
            '';
          };

          apiKeyBypass = mkOption {
            type = types.bool;
            default = false;
            description = ''
              Skip the SSO gate whenever the request carries an X-API-Key header. The
              header is never checked here -- any value passes -- so this is only
              sound in front of an app that authenticates the key itself.
            '';
          };
        };

        locations = mkOption {
          type = types.attrsOf (types.submodule (locationModule config));
        };
      };

      config = {
        acmeRoot = mkDefault null;
        extraConfig = mkIf config.sso.enable (mkBefore (kanidmServerSnippet config.sso));
      };
    };
in
{
  config.services.nginx.appendHttpConfig =
    mkIf
      (lib.any (vhost: vhost.sso.enable && vhost.sso.provider == "kanidm" && vhost.sso.kanidmMeshBypass) (
        builtins.attrValues config.services.nginx.virtualHosts
      ))
      ''
        geo $kanidm_mesh_client {
          default 0;
          ${concatStringsSep "\n" (map (network: "${network} 1;") trustedNetworks)}
        }
      '';

  options.services.nginx = {
    virtualHosts = mkOption {
      type = types.attrsOf (types.submodule vhostModule);
    };

    sso = {
      bypassMaps = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Whether the $sso_ha_bypass and $sso_force_header_bypass maps
          are defined on this host (set by services/sso-nginx-bypass.nix).
          Default for every vhost's sso.haIngressBypass.
        '';
      };
    };
  };
}
