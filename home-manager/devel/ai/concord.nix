# Concord, the multi-agent coordination MCP server.
{ lib, pkgs, ... }:
{
  programs.mcp.servers.concord.command = lib.getExe' pkgs.concord-mcp "concord-mcp";

  home = {
    # Concord reports usage telemetry (IP and country) unless told not to.
    sessionVariables.CONCORD_TELEMETRY_DISABLED = "1";

    packages = [ pkgs.concord-mcp ];
  };
}
