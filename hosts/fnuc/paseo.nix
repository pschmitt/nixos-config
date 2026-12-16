# Paseo (services/paseo.nix): phone app through its relay, and the web UI on
# paseo.fnuc.<mesh domain> and paseo.<main domain> (through the load balancer,
# services/http/paseo.nix). The daemon has no sign-in for the web UI and can
# run commands as the user, so every name is behind the Kanidm gate (paseo-users).
{ config, ... }:
let
  user = config.mainUser.username;
  inherit (config.home-manager.users.${user}.services.paseo) port;

  meshHosts = config.domains.meshHosts "paseo";
  publicHost = "paseo.${config.domains.main}";
in
{
  home-manager.users.${user} = {
    imports = [ ../../services/paseo.nix ];

    services.paseo = {
      enable = true;
      relay.enable = true;
      webUi.enable = true;
      hostnames = meshHosts ++ [ publicHost ];
    };
  };

  services.nginx.virtualHosts.${builtins.head meshHosts} = {
    serverAliases = builtins.tail meshHosts ++ [ publicHost ];
    enableACME = true;
    forceSSL = true;
    sso = {
      enable = true;
      kanidmGroup = "paseo-users";
      displayName = "Paseo";
    };
    locations."/" = {
      proxyPass = "http://127.0.0.1:${toString port}";
      proxyWebsockets = true;
      recommendedProxySettings = true;
      extraConfig = ''
        # The WebSocket stays open.
        proxy_read_timeout 1h;
        proxy_send_timeout 1h;
        proxy_buffering off;
        client_max_body_size 100m;
      '';
    };
  };
}
