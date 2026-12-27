{
  config,
  inputs,
  ...
}:
{
  imports = [
    inputs.jcalapi.homeManagerModules.default
  ];

  sops.secrets = {
    "jcalapi/env" = {
      mode = "0600";
    };
    # OAuth client for "Sign in with Google" on the web page, the fallback for
    # when the shared login below stops working.
    "jcalapi/googleCredentials" = {
      mode = "0600";
    };
    # The Google Workspace MCP's login (see devel/ai/mcp.nix) also covers the
    # calendar, so jcalapi needs no browser sign-in of its own.
    "gmail/mcp/client-id" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
    "gmail/mcp/client-secret" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
    "gmail/mcp/refresh-token" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
  };

  sops.templates."jcalapi-google-credentials.json".content = builtins.toJSON {
    type = "authorized_user";
    client_id = config.sops.placeholder."gmail/mcp/client-id";
    client_secret = config.sops.placeholder."gmail/mcp/client-secret";
    refresh_token = config.sops.placeholder."gmail/mcp/refresh-token";
  };

  services.jcalapi = {
    enable = true;
    google = {
      clientFile = config.sops.secrets."jcalapi/googleCredentials".path;
      credentialsFile = config.sops.templates."jcalapi-google-credentials.json".path;
    };
    port = 7042;
    # Noctalia's calendar shows these events (gui/noctalia-shell.nix)
    pastDaysImport = 90;
    futureDaysImport = 365;
    extraEnvFile = config.sops.secrets."jcalapi/env".path;
    reloadHook = {
      enable = true;
      delaySeconds = 10;
    };
    wantedBy = [ "graphical-session.target" ];
  };

  # sops-nix may render a new secret only after the switch restarted the
  # service: space out the retries so it does not hit the start limit.
  systemd.user.services.jcalapi.Service.RestartSec = 5;
}
