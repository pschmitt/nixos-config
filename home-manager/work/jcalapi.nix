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
    google.credentialsFile = config.sops.templates."jcalapi-google-credentials.json".path;
    port = 7042;
    extraEnvFile = config.sops.secrets."jcalapi/env".path;
    reloadHook = {
      enable = true;
      delaySeconds = 10;
    };
    wantedBy = [ "graphical-session.target" ];
  };
}
