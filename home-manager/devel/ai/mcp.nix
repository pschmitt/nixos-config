# MCP servers shared by all AI clients, and their secrets.
{
  browserNode,
  config,
  lib,
  pkgs,
  ...
}:
let
  domainName = config.domains.main;

  inherit (import ./mcp-proxies.nix { inherit lib pkgs; })
    mcpHttpProxy
    mcpOAuthProxy
    mcpProxy
    mcpWorkspace
    ;

  # Sends Signal messages through the signal-cli daemon of the Hermes gateway
  # (services/hermes.nix), which is reachable over the mesh only.
  signalMcp = pkgs.writers.writePython3Bin "signal-mcp" {
    libraries = [ pkgs.python3Packages.mcp ];
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ../scripts/signal-mcp.py);

  # The Teams MCP and its `msteams` CLI sign in with the Teams login of the
  # work profile of a browser-daemon node instead of opening a local browser,
  # so they also work without a display.
  msteamsMcp = pkgs.msteams-mcp.overrideAttrs (old: {
    makeWrapperArgs = old.makeWrapperArgs ++ [
      "--set-default"
      "TEAMS_MCP_BROWSER_DAEMON_URL"
      (browserNode "rofl-14")
    ];
  });

  # Outlook MCP signs in with the Outlook session of a browser-daemon profile,
  # matching the Teams MCP without starting a local browser or exposing tokens.
  msoutlookMcp = pkgs.msoutlook-mcp.overrideAttrs (old: {
    makeWrapperArgs = old.makeWrapperArgs ++ [
      "--set-default"
      "MSOUTLOOK_BROWSER_DAEMON_URL"
      (browserNode "rofl-14")
      "--set-default"
      "MSOUTLOOK_BROWSER_DAEMON_PROFILE"
      "work"
    ];
  });
in
{
  assertions = [
    {
      assertion = domainName != null;
      message = ''
        Unable to determine the main domain for AI MCP configuration.
        Define `domains.main` in the NixOS host configuration.
      '';
    }
  ];

  sops.secrets = {
    "n8n/mcp/token" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
    # Bichon (email archive) API access token, read-only lookups.
    "bichon/mcp/token" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
    # Tailscale OAuth client (trust credential, scope "all") for the
    # tailscale-mcp admin server.
    "tailscale/mcp/client-id" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
    "tailscale/mcp/client-secret" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
    "opentodo/mcp/token" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
    # Own Google Cloud OAuth client (project "Gmail MCP") and the refresh
    # token from its one-time consent, for the Google Workspace MCP server.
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
    "trek/mcp/client-id" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
    "trek/mcp/client-secret" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
    # GEC Slack workspace user token (xoxp-...), lets the Slack MCP server
    # read/post as Philipp's own Slack identity rather than a bot user.
    "slack/gec-chat/xoxp-token" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
    # The user's own number, behind the `me` recipient of the signal MCP.
    "signal/me" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
    # The bot account's own number, behind `self` (quote or react to its
    # own messages).
    "signal/self" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
    # MCP uses the same host-specific Philipp Schmitt PAT:
    # `nixos-config (<HOSTNAME>)`.
    "home-assistant/token" = {
      mode = "0600";
      sopsFile = config.host.sopsFile;
    };
    "home-assistant/mcp-url" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
  };

  programs.mcp = {
    enable = true;
    servers = {
      n8n-mcp = mcpHttpProxy {
        url = "https://n8n.${domainName}/mcp-server/http";
        tokenFile = config.sops.secrets."n8n/mcp/token".path;
      };
      opentodo = mcpHttpProxy {
        url = "https://todo.${domainName}/mcp";
        tokenFile = config.sops.secrets."opentodo/mcp/token".path;
      };
      home-assistant = {
        command = lib.getExe (
          pkgs.writeShellApplication {
            name = "ha-mcp-proxy";
            # The URL contains a secret; the proxy logs it at lower levels.
            text = ''
              exec ${mcpProxy}/bin/mcp-proxy \
                --transport streamablehttp \
                --log-level CRITICAL \
                --verify-ssl "''${SSL_CERT_FILE:-${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt}"
            '';
          }
        );
        env = {
          SSE_URL.file = config.sops.secrets."home-assistant/mcp-url".path;
          API_ACCESS_TOKEN.file = config.sops.secrets."home-assistant/token".path;
        };
      };
      bichon = {
        command = lib.getExe pkgs.bichon-mcp;
        env = {
          BICHON_ACCESS_TOKEN.file = config.sops.secrets."bichon/mcp/token".path;
          BICHON_BASE_URL = "https://bichon.${domainName}";
        };
      };
      trek = mcpOAuthProxy {
        url = "https://trek.${domainName}/mcp";
        tokenUrl = "https://trek.${domainName}/oauth/token";
        clientIdFile = config.sops.secrets."trek/mcp/client-id".path;
        clientSecretFile = config.sops.secrets."trek/mcp/client-secret".path;
      };
      # Hosted Sentry MCP (sentry.io). It signs in with OAuth, which the
      # clients handle themselves (Claude Code: /mcp -> sentry -> Authenticate),
      # so it is a plain remote server rather than an mcp-proxy with a token.
      sentry.url = "https://mcp.sentry.dev/mcp";
      # NetBird's MCP server is built into the management API (streamable
      # HTTP, NetBird Cloud). Clients sign in with OAuth and the user picks
      # read-only or read/write there (Claude Code: /mcp -> netbird).
      netbird.url = "https://api.netbird.io/api/mcp";
      # Peek parcel tracker (rofl-10). OAuth with dynamic client registration,
      # signed in through Kanidm (Claude Code: /mcp -> peek -> Authenticate).
      peek.url = "https://peek.${domainName}/mcp";
      # Google Workspace MCP (Gmail, incl. send).
      google-workspace = mcpWorkspace {
        version = "2.3.0";
        tools = [
          "gmail"
          "calendar"
        ];
        scopes = [
          "openid"
          "https://www.googleapis.com/auth/userinfo.email"
          "https://www.googleapis.com/auth/userinfo.profile"
          "https://www.googleapis.com/auth/gmail.readonly"
          "https://www.googleapis.com/auth/gmail.modify"
          "https://www.googleapis.com/auth/gmail.compose"
          "https://www.googleapis.com/auth/gmail.send"
          "https://www.googleapis.com/auth/gmail.labels"
          "https://www.googleapis.com/auth/gmail.settings.basic"
          "https://www.googleapis.com/auth/calendar"
        ];
        clientIdFile = config.sops.secrets."gmail/mcp/client-id".path;
        clientSecretFile = config.sops.secrets."gmail/mcp/client-secret".path;
        refreshTokenFile = config.sops.secrets."gmail/mcp/refresh-token".path;
      };
      obsidian = {
        command = "${pkgs.mcp-server-filesystem}/bin/mcp-server-filesystem";
        args = [ "${config.xdg.userDirs.documents}/notes" ];
      };
      tmux = {
        command = lib.getExe pkgs.tmux-mcp-compat;
        args = [ "${pkgs.tmux-mcp}/bin/tmux-mcp-rs" ];
      };
      signal = {
        command = lib.getExe signalMcp;
        args = [
          "--url"
          "http://rofl-10.${config.domains.netbird}:8712"
          "--recipient"
          "me=${config.sops.secrets."signal/me".path}"
          "--recipient"
          "self=${config.sops.secrets."signal/self".path}"
        ];
      };
      slack = {
        command = "${pkgs.slack-mcp-server}/bin/slack-mcp-server";
        env = {
          SLACK_MCP_XOXP_TOKEN.file = config.sops.secrets."slack/gec-chat/xoxp-token".path;
          SLACK_MCP_ADD_MESSAGE_TOOL = "true";
        };
      };
      msteams.command = lib.getExe msteamsMcp;
      # Bound to the configured client (home-manager/devel/rworker.nix).
      rworker.command = lib.getExe config.programs.rworker.mcp.finalPackage;
      outlook.command = lib.getExe msoutlookMcp;
      # Full Tailscale v2 admin API (read/write), like the NetBird MCP.
      tailscale = {
        command = lib.getExe pkgs.tailscale-mcp;
        env = {
          TAILSCALE_OAUTH_CLIENT_ID.file = config.sops.secrets."tailscale/mcp/client-id".path;
          TAILSCALE_OAUTH_CLIENT_SECRET.file = config.sops.secrets."tailscale/mcp/client-secret".path;
        };
      };
      todoist = {
        command = lib.getExe pkgs.todoist-mcp;
        env.TODOIST_API_KEY.file = config.sops.secrets."todoist/api_token".path;
      };
    };
  };

  home.packages = [ msteamsMcp ];
}
