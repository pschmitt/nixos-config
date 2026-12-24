# MCP servers of the main Hermes, and the browser-daemon token they use.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (import ./mcp-lib.nix { inherit config lib pkgs; }) browserMcps browserToken mailMcp;
in
{
  # Root only: hermes-browser-token derives Hermes' limited token from it.
  sops.secrets."browser-daemon/cluster-secret".restartUnits = [ "hermes-agent.service" ];

  services.hermes-agent.settings = {
    mcp_servers = {
      n8n-mcp = {
        url = "https://n8n.${config.domains.main}/mcp-server/http";
        headers.Authorization = "Bearer \${MCP_N8N_API_KEY}";
        connect_timeout = 30;
        timeout = 90;
      };
      immich = {
        command = "${pkgs.immich-mcp}/bin/ImmichMCP";
        args = [ "--stdio" ];
        env = {
          IMMICH_BASE_URL = "http://127.0.0.1:${toString config.services.immich.port}";
          IMMICH_API_KEY = "\${IMMICH_API_KEY}";
          IMMICH_TOOL_MODE = "gateway";
        };
        connect_timeout = 30;
        timeout = 90;
      };
      # hermes-agent's terminal/execute_code sandbox unconditionally strips
      # GH_TOKEN/GITHUB_TOKEN regardless of config (GHSA-rhgp-j443-p4rf), so
      # raw `gh` in a shell tool call never sees credentials. MCP servers
      # run in the main gateway process instead and aren't subject to that
      # strip, so GitHub access goes through the official MCP servers here.
      github-gh-brkn-lol = {
        command = "${pkgs.github-mcp-server}/bin/github-mcp-server";
        args = [
          "stdio"
          "--toolsets"
          "default,notifications"
        ];
        env = {
          GITHUB_PERSONAL_ACCESS_TOKEN = "\${GH_BRKN_LOL_TOKEN}";
        };
        connect_timeout = 30;
        timeout = 90;
      };
      mail = mailMcp {
        key = "main";
        localPart = "hermes";
        displayName = "Hermes";
        home = ".hermes";
        uploadDirs = [
          "attachments"
          "uploads"
          "cache/documents"
          "cache/images"
        ];
      };
      github-pschmitt = {
        command = "${pkgs.github-mcp-server}/bin/github-mcp-server";
        args = [
          "stdio"
          "--toolsets"
          "default,notifications"
        ];
        env = {
          GITHUB_PERSONAL_ACCESS_TOKEN = "\${GH_PSCHMITT_TOKEN}";
        };
        connect_timeout = 30;
        timeout = 90;
      };
    }
    // browserMcps;
  };

  systemd.services.hermes-agent.serviceConfig = {
    # As root, and without it only the browser is missing. Runs between the
    # steps of profiles.nix (1100) and agent.nix (1300).
    ExecStartPre = lib.mkOrder 1200 [
      "-+${lib.getExe browserToken} ${config.services.hermes-agent.group}"
    ];
    # A restart (Restart=always) renews the browser token in time.
    RuntimeMaxSec = "25d";
  };
}
