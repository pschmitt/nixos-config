{
  config,
  lib,
  pkgs,
  ...
}:
let
  claudeWorkSettings = (pkgs.formats.json { }).generate "claude-work-settings.json" {
    statusLine = config.programs.claude-code.settings.statusLine;
    # Same hooks as claude: secret guard/scan, tmux window naming and the
    # tmux-agentbar states. CLAUDE_CONFIG_DIR points elsewhere, so the
    # HM-managed settings.json never reaches claude-work.
    inherit (config.programs.claude-code.settings) env hooks teammateDefaultModel;
  };

  claudeWork = pkgs.writeShellApplication {
    name = "claude-work";

    text = ''
      : "''${HOME:?HOME must be set}"

      # The claude.ai login lives in CLAUDE_CONFIG_DIR, so this alone keeps the
      # work account apart. Do not point ANTHROPIC_CONFIG_DIR (the profile store
      # for Console/ant/WIF sign-ins) here: Claude Code refuses its file tools
      # anywhere in that store, which would include memory and transcripts.
      export CLAUDE_CONFIG_DIR="''${XDG_CONFIG_HOME:-$HOME/.config}/claude-work"
      export CLAUDE_CODE_SUBAGENT_MODEL="sonnet"
      export CLAUDE_CODE_SUBAGENT_MODEL_FORCE="1"

      exec ${config.programs.claude-code.package}/bin/claude \
        --settings "${claudeWorkSettings}" \
        "$@"
    '';
  };
in
{
  programs.zsh.shellAliases.clw = "claude-work";

  programs.resume.agents.claude-work = {
    package = claudeWork;
    executable = "claude-work";
    kind = "claude";
    configDir = "${config.xdg.configHome}/claude-work";
    resumeArgs = [ "--resume" ];
  };

  home.file = {
    ".config/claude-work/rules/context.md".source = ../devel/CONTEXT.md;
    ".config/claude-work/keybindings.json".source = ../devel/claude-keybindings.json;
    ".config/claude-work/skills" = {
      source = config.programs.claude-code.skills;
      recursive = true;
    };
    # `claude-work` runs with CLAUDE_CONFIG_DIR pointed at a separate
    # directory (see claudeWork above), so it never sees the MCP servers
    # from programs.mcp.servers (home-manager/devel/ai.nix): those are
    # delivered to the default XDG Claude config dir as a generated
    # "claude-code-home-manager" personal plugin. Symlink that same plugin
    # in here so claude-work gets the same MCP servers.
    ".config/claude-work/skills/claude-code-home-manager".source =
      config.lib.file.mkOutOfStoreSymlink "${config.programs.claude-code.configDir}/skills/claude-code-home-manager";
  };

  home.packages = [ claudeWork ];
}
