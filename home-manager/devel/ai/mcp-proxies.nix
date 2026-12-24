# Helpers that turn a remote or PyPI MCP server into a local command. Secrets
# are read from their files when the command starts.
{ lib, pkgs, ... }:
let
  # Keep the proxy on the stable Python set: unstable mcp-proxy requires MCP
  # 1.27.1, while unstable currently ships MCP 2.x.
  mcpProxy = pkgs.stable.mcp-proxy;
in
{
  inherit mcpProxy;

  # Remote (streamable-HTTP) MCP server reached through mcp-proxy. It trusts
  # SSL_CERT_FILE when set (claude-ogl/codex-ogl route traffic through
  # Secretgate's TLS interception and point it at that CA). The bearer
  # token is injected via `env.API_ACCESS_TOKEN.file`: home-manager's MCP module
  # generates a wrapper that reads the sops secret at startup (see
  # lib.hm.mcp.wrapEnvFilesCommand), so no hand-rolled token-reading script is
  # needed.
  mcpHttpProxy =
    {
      url,
      tokenFile,
    }:
    let
      proxy = pkgs.writeShellApplication {
        name = "mcp-http-proxy-${builtins.substring 0 8 (builtins.hashString "sha256" url)}";
        text = ''
          exec ${mcpProxy}/bin/mcp-proxy \
            --transport streamablehttp \
            --verify-ssl "''${SSL_CERT_FILE:-${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt}" \
            ${lib.escapeShellArg url}
        '';
      };
    in
    {
      command = lib.getExe proxy;
      env.API_ACCESS_TOKEN.file = tokenFile;
    };

  # TREK uses OAuth client credentials for unattended MCP clients. Keep the
  # client credentials in SOPS and read them only when the proxy starts.
  mcpOAuthProxy =
    {
      url,
      tokenUrl,
      clientIdFile,
      clientSecretFile,
    }:
    let
      proxy = pkgs.writeShellApplication {
        name = "mcp-trek";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.jq
        ];
        text = ''
          client_id=$(<${lib.escapeShellArg clientIdFile})
          client_secret=$(<${lib.escapeShellArg clientSecretFile})
          access_token=$(curl --fail-with-body --silent --show-error \
            --data-urlencode grant_type=client_credentials \
            --data-urlencode client_id="$client_id" \
            --data-urlencode client_secret="$client_secret" \
            ${lib.escapeShellArg tokenUrl} | jq --exit-status --raw-output .access_token)
          API_ACCESS_TOKEN="$access_token" exec ${mcpProxy}/bin/mcp-proxy \
            --transport streamablehttp \
            --verify-ssl "''${SSL_CERT_FILE:-${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt}" \
            ${lib.escapeShellArg url}
        '';
      };
    in
    {
      command = lib.getExe proxy;
    };

  # Google Workspace MCP (taylorwilsdon/google_workspace_mcp): Gmail incl.
  # sending. Its fastmcp dependency is broken in nixpkgs, so it runs from PyPI
  # through uv at a pinned version. It normally does its own browser consent;
  # the wrapper instead seeds its credential store from the refresh token we
  # already hold (in SOPS) and starts it in single-user mode.
  mcpWorkspace =
    {
      version,
      tools,
      clientIdFile,
      clientSecretFile,
      refreshTokenFile,
      scopes,
    }:
    let
      wrapper = pkgs.writeShellApplication {
        name = "workspace-mcp-wrapper";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.jq
          pkgs.uv
        ];
        text = ''
          client_id=$(<${lib.escapeShellArg clientIdFile})
          client_secret=$(<${lib.escapeShellArg clientSecretFile})
          refresh_token=$(<${lib.escapeShellArg refreshTokenFile})
          access_token=$(curl --fail-with-body --silent --show-error \
            --data-urlencode grant_type=refresh_token \
            --data-urlencode client_id="$client_id" \
            --data-urlencode client_secret="$client_secret" \
            --data-urlencode refresh_token="$refresh_token" \
            https://oauth2.googleapis.com/token | jq --exit-status --raw-output .access_token)
          email=$(curl --fail-with-body --silent --show-error \
            --header "Authorization: Bearer $access_token" \
            https://gmail.googleapis.com/gmail/v1/users/me/profile \
            | jq --exit-status --raw-output .emailAddress)

          creds_dir="''${XDG_RUNTIME_DIR:-/tmp}/workspace-mcp-$(id -u)/credentials"
          mkdir -p "$creds_dir"
          chmod 700 "$creds_dir"
          (
            umask 077
            jq --null-input \
              --arg client_id "$client_id" \
              --arg client_secret "$client_secret" \
              --arg refresh_token "$refresh_token" \
              --argjson scopes ${lib.escapeShellArg (builtins.toJSON scopes)} \
              '{token: null, refresh_token: $refresh_token,
                token_uri: "https://oauth2.googleapis.com/token",
                client_id: $client_id, client_secret: $client_secret,
                scopes: $scopes, expiry: null}' \
              > "$creds_dir/$email.json"
          )

          export WORKSPACE_MCP_CREDENTIALS_DIR="$creds_dir"
          export USER_GOOGLE_EMAIL="$email"
          export GOOGLE_OAUTH_CLIENT_ID="$client_id"
          export GOOGLE_OAUTH_CLIENT_SECRET="$client_secret"
          export OAUTHLIB_INSECURE_TRANSPORT=1
          exec uvx --python ${lib.getExe pkgs.python3} \
            --from ${lib.escapeShellArg "workspace-mcp==${version}"} workspace-mcp \
            --single-user --tools ${lib.escapeShellArgs tools}
        '';
      };
    in
    {
      command = lib.getExe wrapper;
    };
}
