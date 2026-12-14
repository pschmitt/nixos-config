# maoline watches what the cloud providers do to the VMs. It runs as a user
# service with the user's own clouds.yaml and sends warnings and critical
# events to Signal through Home Assistant. The private host module adds the
# clouds to `services.maoline.settings`.
{ config, inputs, ... }:
{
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
          notify = [
            {
              type = "command";
              command = [ (lib.getExe signal) ];
              min_severity = "warning";
            }
          ];
        };
      };

      sops.secrets."home-assistant/token" = {
        mode = "0600";
        sopsFile = config.host.sopsFile;
      };
    };
}
