{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  agentTmuxContextHook = pkgs.agent-tmux-context-hook;
  agentSecretGuard = pkgs.agent-secret-guard;
  agentSecretScan = pkgs.agent-secret-scan;
  concord = lib.getExe' pkgs.concord-mcp "concord";
  aiMemory = pkgs.llm-agents.ai-memory;
  harness = inputs.tmux-harness.lib;
  aiMemoryDataDir = "${config.mainUser.homeDirectory}/.local/share/ai-memory";
  aiMemoryServerUrl = "https://ai-memory.${config.domains.main}";
  aiMemoryHook =
    event:
    "${lib.getExe aiMemory} --data-dir ${aiMemoryDataDir} hook --event ${event} --agent codex --server-url ${aiMemoryServerUrl}";
  hooksDir = pkgs.symlinkJoin {
    name = "codex-managed-hooks";
    paths = [
      agentSecretGuard
      agentSecretScan
      agentTmuxContextHook
      aiMemory
      pkgs.concord-mcp
      pkgs.tmux-harness
    ];
  };
  run = command: statusMessage: {
    type = "command";
    inherit command statusMessage;
  };
  # Agent states for tmux-harnessd (see home-manager/devel/tmux-harnessd.nix)
  harnessHooks = lib.mapAttrs (
    event:
    map (
      group: group // { hooks = map (h: h // { statusMessage = "tmux-harness: ${event}"; }) group.hooks; }
    )
  ) (harness.codexHooks { command = lib.getExe' pkgs.tmux-harness "tmux-harness"; });
  own = {
    SessionStart = [
      {
        hooks = [
          (run (aiMemoryHook "session-start") "ai-memory: session start")
          (run "${concord} inbox register --from-hook --provider codex" "Concord: inbox register")
          (run (lib.getExe agentTmuxContextHook) "Naming tmux window")
        ];
      }
    ];
    UserPromptSubmit = [
      {
        hooks = [
          (run (lib.getExe agentTmuxContextHook) "Checking tmux window name")
          (run (aiMemoryHook "user-prompt-submit") "ai-memory: user prompt submit")
        ];
      }
    ];
    PreToolUse = [
      {
        matcher = "^Bash$";
        hooks = [
          (run (lib.getExe agentSecretGuard) "Checking for credential leaks")
        ];
      }
      {
        matcher = "";
        hooks = [
          (run (aiMemoryHook "pre-tool-use") "ai-memory: pre tool use")
        ];
      }
    ];
    PostToolUse = [
      {
        matcher = ".*";
        hooks = [
          (run (lib.getExe agentSecretScan) "Scanning tool output for credentials")
          (run (aiMemoryHook "post-tool-use") "ai-memory: post tool use")
          (run "${concord} inbox drain --from-hook --provider codex --format post-tool-use" "Concord: inbox drain (post-tool)")
        ];
      }
    ];
    PreCompact = [
      {
        hooks = [
          (run (aiMemoryHook "pre-compact") "ai-memory: pre compact")
        ];
      }
    ];
    Stop = [
      {
        hooks = [
          (run (aiMemoryHook "stop") "ai-memory: stop")
          (run "${concord} inbox drain --from-hook --provider codex --format stop" "Concord: inbox drain")
        ];
      }
    ];
    SessionEnd = [
      {
        hooks = [
          (run (aiMemoryHook "session-end") "ai-memory: session end")
        ];
      }
    ];
  };
in
{
  environment.etc."codex/requirements.toml".source =
    (pkgs.formats.toml { }).generate "codex-requirements.toml"
      {
        hooks =
          harness.mergeHooks [
            own
            harnessHooks
          ]
          // {
            managed_dir = "${hooksDir}/bin";
          };
      };
}
