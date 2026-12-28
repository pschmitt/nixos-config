{
  config,
  lib,
  pkgs,
  ...
}:
let
  claudeWorkColor =
    "#"
    + (lib.findFirst (a: a.id == "claude-work") (throw "missing claude-work in ../cli/agents.nix") (
      import ../cli/agents.nix
    )).color;

  claudeWorkTheme = (pkgs.formats.json { }).generate "claude-work-purple-theme.json" {
    name = "Claude Work Purple";
    base = "dark";
    overrides = {
      clawd_body = claudeWorkColor;
    };
  };

  claudeWorkSettings = (pkgs.formats.json { }).generate "claude-work-settings.json" {
    theme = "custom:work-purple";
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
      # The work `claude setup-token` token (see the claude wrapper in
      # ../devel/ai.nix); a host without it falls back to the stored login.
      export CLAUDE_OAUTH_TOKEN_FILE=${config.sops.secrets."claude/oauth-token/work".path}
      export CLAUDE_STATUSLINE_ACCOUNT=WRK
      unset CLAUDE_CODE_OAUTH_TOKEN
      export CLAUDE_CODE_SUBAGENT_MODEL="sonnet"
      export CLAUDE_CODE_SUBAGENT_MODEL_FORCE="1"

      exec ${config.programs.claude-code.package}/bin/claude \
        --settings "${claudeWorkSettings}" \
        "$@"
    '';
  };
in
{
  sops.secrets."claude/oauth-token/work" = {
    mode = "0600";
    sopsFile = config.host.sopsDefaultFile;
  };

  programs.zsh.shellAliases.clw = "claude-work";

  programs.resume.agents.claude-work = {
    kind = "claude";
    configDir = "${config.xdg.configHome}/claude-work";
  };

  home = {
    file = {
      ".config/claude-work/rules/context.md".source = ../devel/CONTEXT.md;
      ".config/claude-work/keybindings.json".source = ../devel/claude-keybindings.json;
      ".config/claude-work/themes/work-purple.json".source = claudeWorkTheme;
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

    activation.claudeWorkTheme = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      settings_file="${config.xdg.configHome}/claude-work/settings.json"
      mkdir -p "$(${pkgs.coreutils}/bin/dirname "$settings_file")"
      if [[ -f "$settings_file" ]]
      then
        tmp_file="$(${pkgs.coreutils}/bin/mktemp "$settings_file.XXXXXX")"
        ${lib.getExe pkgs.jq} '.theme = "custom:work-purple"' "$settings_file" > "$tmp_file" \
          && mv "$tmp_file" "$settings_file" \
          || rm -f "$tmp_file"
      else
        printf '{\n  "theme": "custom:work-purple"\n}\n' > "$settings_file"
      fi
    '';

    packages = [ claudeWork ];
  };
}
