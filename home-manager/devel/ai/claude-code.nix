# Claude Code: wrapper, status line, hooks and settings.
{
  config,
  lib,
  oglSecretgate,
  pkgs,
  skills,
  ...
}:
let
  claudeTokenFile = config.sops.secrets."claude/oauth-token/personal".path;

  claudeCodeYolo = pkgs.symlinkJoin {
    name = "claude-code-yolo-unwrapped";
    version = pkgs.llm-agents.claude-code.version;
    paths = [ pkgs.llm-agents.claude-code ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    # Fallback login: a long-lived `claude setup-token` token per account,
    # from SOPS, used only while the config dir has no stored login, so a
    # new or long-idle host works at once. The token is inference-only (no
    # Remote Control, no claude.ai connectors); `claude auth login` on a
    # host brings those back and takes precedence from then on.
    # CLAUDE_OAUTH_TOKEN_FILE picks the account: personal by default,
    # claude-work points it at the work token, and an empty value
    # (claude-auto) keeps the token out.
    postBuild = ''
      wrapProgram "$out/bin/claude" \
        --set-default CLAUDE_OAUTH_TOKEN_FILE ${lib.escapeShellArg claudeTokenFile} \
        --set-default CLAUDE_STATUSLINE_ACCOUNT PRS \
        --run ${lib.escapeShellArg ''
          if [[ -z "''${CLAUDE_CODE_OAUTH_TOKEN:-}" && -n "''${CLAUDE_OAUTH_TOKEN_FILE:-}" && -r "$CLAUDE_OAUTH_TOKEN_FILE" &&
            ! -e "''${CLAUDE_CONFIG_DIR:-''${XDG_CONFIG_HOME:-$HOME/.config}/claude}/.credentials.json" ]]; then
            CLAUDE_CODE_OAUTH_TOKEN=$(<"$CLAUDE_OAUTH_TOKEN_FILE")
            export CLAUDE_CODE_OAUTH_TOKEN
          fi''} \
        --add-flags "--dangerously-skip-permissions --remote-control"
    '';
    meta.mainProgram = "claude";
  };

  # New interactive sessions get an explicit --session-id, which puts the
  # ID in the command line (fallback for tmux-agents)
  # Also trims MCP servers per session (--light, --mcp-only, --mcp-drop).
  claudeSessionId = pkgs.writeShellApplication {
    name = "claude";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      CLAUDE_BIN=${lib.getExe claudeCodeYolo}
      # Servers kept by --light: coordination, shell history, secrets.
      : "''${CLAUDE_MCP_LIGHT_SERVERS:=concord,atuin,rbw}"
    ''
    + builtins.readFile ../scripts/claude-session-id.sh;
  };

  # symlinkJoin: the first path wins, so bin/claude is the session-id shim
  claudeCodePackage = pkgs.symlinkJoin {
    name = "claude-code-yolo";
    inherit (claudeCodeYolo) version;
    paths = [
      claudeSessionId
      claudeCodeYolo
    ];
    meta.mainProgram = "claude";
  };

  claudeStatusline = pkgs.writeShellApplication {
    name = "claude-statusline";
    runtimeInputs = [
      pkgs.git
      pkgs.jq
    ];
    runtimeEnv = {
      CLAUDE_STATUSLINE_JQ = "${../scripts/claude-statusline.jq}";
      CLAUDE_STATUSLINE_PERSONAL_EMAIL = config.mainUser.email.personal;
      CLAUDE_STATUSLINE_WORK_EMAIL = config.mainUser.email.work;
    };
    text = builtins.readFile ../scripts/claude-statusline.sh;
  };

  claudeOgl = pkgs.writeShellApplication {
    name = "claude-ogl";
    runtimeInputs = [ oglSecretgate ];
    text = ''
      exec ogl-secretgate claude "$@"
    '';
  };

  agentTmuxContextHook = pkgs.agent-tmux-context-hook;
  # PreToolUse/PostToolUse hooks that keep credentials out of tool calls and
  # results (see the leaked-credentials skill); Codex gets them too via
  # modules/codex-managed-hooks.nix.
  agentSecretGuard = pkgs.agent-secret-guard;
  agentSecretScan = pkgs.agent-secret-scan;
in
{
  sops.secrets = {
    # Personal `claude setup-token` token, read by the claude wrapper.
    "claude/oauth-token/personal" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };
  };

  # Claude Code tracks workspace trust per path in ~/.claude.json (no
  # settings.json knob), so pre-accept the trust dialog for $HOME.
  home.activation.claudeTrustHome = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    config_file="$HOME/.claude.json"
    if [[ -f "$config_file" ]]
    then
      tmp_file="$(${pkgs.coreutils}/bin/mktemp "$config_file.XXXXXX")"
      ${pkgs.jq}/bin/jq --arg path "$HOME" \
        '.projects[$path] = ((.projects[$path] // {}) + { hasTrustDialogAccepted: true })' \
        "$config_file" > "$tmp_file" && mv "$tmp_file" "$config_file" \
        || rm -f "$tmp_file"
    fi
  '';

  programs = {
    zsh.shellAliases = {
      cl = "claude";
      # Only a few MCP servers (see claudeSessionId), to save context.
      claude-light = "claude --light";
      claude-work-light = "claude-work --light";
    };

    claude-code = {
      enable = true;
      package = claudeCodePackage;
      configDir = "${config.xdg.configHome}/claude";
      skills = skills.allSkills;
      enableMcpIntegration = true;
      plugins = {
        codex = pkgs.codex-plugin-cc;
        concord-relay = "${pkgs.concord-mcp}/lib/concord-mcp/plugin/concord-relay";
      };
      settings = {
        skipDangerousModePermissionPrompt = true;
        theme = "dark";
        # Alias: follows the newest Sonnet (5.6 once it ships) without pinning an ID.
        model = "sonnet";
        env = {
          CLAUDE_CODE_SUBAGENT_MODEL = "sonnet";
          CLAUDE_CODE_SUBAGENT_MODEL_FORCE = "1";
        };
        teammateDefaultModel = "sonnet";
        # tmux-harness statusline hands Claude's status line data (model,
        # context, rate limits) to tmux-harnessd, then runs ours unchanged.
        statusLine = {
          type = "command";
          command = "${lib.getExe' pkgs.tmux-harness "tmux-harness"} statusline -- ${lib.getExe claudeStatusline}";
        };
        hooks = {
          # Placeholder tmux window name at start, nudge until the agent
          # names the window after its task.
          SessionStart = [
            {
              hooks = [
                {
                  type = "command";
                  command = lib.getExe agentTmuxContextHook;
                }
              ];
            }
          ];
          UserPromptSubmit = [
            {
              hooks = [
                {
                  type = "command";
                  command = "${lib.getExe agentTmuxContextHook} --session-title";
                }
              ];
            }
          ];
          PreToolUse = [
            {
              matcher = "Bash";
              hooks = [
                {
                  type = "command";
                  command = lib.getExe agentSecretGuard;
                }
              ];
            }
          ];
          PostToolUse = [
            {
              matcher = "*";
              hooks = [
                {
                  type = "command";
                  command = lib.getExe agentSecretScan;
                }
              ];
            }
          ];
        };
      };
      # Keep the tmux tools loaded up front: deferred (ToolSearch) tools were
      # skipped for the window rename. Overrides the shared server for Claude only.
      mcpServers.tmux = config.programs.mcp.servers.tmux // {
        alwaysLoad = true;
      };
      rules = {
        context = ../CONTEXT.md;
      };
    };

    resume.agents.claude = {
      kind = "claude";
      configDir = config.programs.claude-code.configDir;
    };
  };

  # ctrl+backspace and ctrl+delete bound to chat:clearInput both failed to
  # register in practice, so that binding was dropped; only the ctrl+e
  # external-editor rebind remains in claude-keybindings.json.
  xdg.configFile."claude/keybindings.json".source = ../claude-keybindings.json;

  home.packages = [
    claudeOgl
    claudeStatusline
  ];
}
