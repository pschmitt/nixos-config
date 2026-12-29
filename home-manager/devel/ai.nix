# AI coding agents, their MCP servers and skills. Each file in ./ai holds one
# concern.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  args = {
    inherit config lib pkgs;
    browserNode = host: "https://browser.${host}.${config.domains.netbird}";
    # Skill trees, used by every client.
    skills = import ./ai/skills.nix { inherit config lib pkgs; };
    # Used by claude-ogl and codex-ogl.
    oglSecretgate = import ./ai/ogl-secretgate.nix { inherit pkgs; };
  };
in
{
  # home-assistant/token, for the Home Assistant MCP server (./ai/mcp.nix)
  imports = [ ../home-assistant-secrets.nix ];

  options.dotfiles.aiSkills.extraSources = lib.mkOption {
    type = lib.types.listOf lib.types.path;
    default = [ ];
    description = ''
      Extra skill-set directories merged in alongside ./skills (each is a
      container of named skill subdirectories, same shape as ./skills
      itself), for skills contributed by other modules on this same host
      (e.g. a private flake input's own skills, not fit for the public
      repo).
    '';
  };

  # Merged here instead of listed in `imports`: the parts keep this module's
  # position, so lists shared with other modules (packages, hooks) keep their
  # order.
  config = lib.mkMerge (
    [
      {
        home.packages = [
          # vscode forks
          # pkgs.llm-agents.antigravity
          # pkgs.llm-agents.code-cursor

          # cli
          pkgs.llm-agents.ccusage
          # pkgs.llm-agents.cursor-cli
          # pkgs.llm-agents.kilocode-cli
        ];
      }
    ]
    ++ map (part: import part args) [
      ./ai/mcp.nix
      ./ai/browser.nix
      ./ai/claude-code.nix
      ./ai/codex.nix
      ./ai/antigravity.nix
      ./ai/opencode.nix
      ./ai/copilot.nix
      ./ai/concord.nix
    ]
  );
}
