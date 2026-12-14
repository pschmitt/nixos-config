# maoline watches what the cloud providers do to the VMs. It runs as a user
# service with the user's own clouds.yaml and sends warnings and critical
# events to Signal through Home Assistant. The private host module adds the
# clouds to `services.maoline.settings`.
#
# The dashboard is mao.<main domain>: nginx here (and on the load-balancer
# backends, services/http/maoline.nix) passes it to maoline, which signs
# people in with Kanidm itself (client maoline, group maoline-users).
{ config, inputs, ... }:
let
  port = 8722;
  osDomain = config.domains.main;
  host = "mao.${config.domains.main}";
in
{
  services.nginx.virtualHosts.${host} = {
    serverAliases = config.domains.meshHosts "mao";
    enableACME = true;
    forceSSL = true;
    locations."/" = {
      proxyPass = "http://127.0.0.1:${toString port}";
      recommendedProxySettings = true;
    };
  };

  home-manager.users.${config.mainUser.username} =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      signal = pkgs.writeShellApplication {
        name = "maoline-signal";
        runtimeInputs = [
          pkgs.curl
          pkgs.jq
        ];
        text = ''
          token="$(< "${config.sops.secrets."home-assistant/token".path}")"
          jq -n --arg m "$(printf '**[MAOLINE | %s]**\n%s\n%s' \
            "$MAOLINE_SEVERITY" "$MAOLINE_SUMMARY" "$MAOLINE_KIND $MAOLINE_EVENT_ID")" \
            '{message: $m}' |
            curl -fsS -o /dev/null \
              -H @<(printf 'Authorization: Bearer %s\n' "$token") \
              -H 'Content-Type: application/json' --data @- \
              "''${HASS_SERVER:-http://10.5.1.1:8123}/api/services/notify/signal_me"
        '';
      };
    in
    {
      imports = [ inputs.maoline.homeManagerModules.default ];

      services.maoline = {
        enable = true;
        settings = {
          # The OpenStack projects come from the private host module.
          web = {
            listen = "127.0.0.1:${toString port}";
            oidc = {
              issuer = "https://id.${osDomain}/oauth2/openid/maoline";
              client_id = "maoline";
              client_secret_file = config.sops.secrets."maoline/oidc-client-secret".path;
              redirect_url = "https://${host}/auth/callback";
              # The Kanidm client maps groups_name (short group names).
              scopes = [
                "openid"
                "profile"
                "email"
                "groups_name"
              ];
              allowed_groups = [ "maoline-users" ];
            };
          };
          notify = [
            {
              type = "command";
              command = [ (lib.getExe signal) ];
              min_severity = "warning";
            }
          ];
        };
      };

      sops.secrets = {
        "home-assistant/token" = {
          mode = "0600";
          sopsFile = config.host.sopsFile;
        };
        "maoline/oidc-client-secret" = {
          mode = "0600";
          sopsFile = config.host.sopsFile;
        };
      };
    };
}
