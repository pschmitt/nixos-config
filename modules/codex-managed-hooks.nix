{
  config,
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
  # Agent states for the tmux sidebar (see home-manager/devel/tmux-agentbar.nix)
  agentbarHook = "${lib.getExe pkgs.tmux-agentbar} hook";
  # Agent states for tmux-harnessd (see home-manager/devel/tmux-harnessd.nix)
  harnessHook = "${lib.getExe' pkgs.tmux-harness "tmux-harness"} hook";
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
      pkgs.tmux-agentbar
      pkgs.tmux-harness
    ];
  };
in
{
  environment.etc."codex/requirements.toml".text = ''
    [hooks]
    managed_dir = "${hooksDir}/bin"

    [[hooks.SessionStart]]
    [[hooks.SessionStart.hooks]]
    type = "command"
    command = "${aiMemoryHook "session-start"}"
    statusMessage = "ai-memory: session start"

    [[hooks.SessionStart.hooks]]
    type = "command"
    command = "${concord} inbox register --from-hook --provider codex"
    statusMessage = "Concord: inbox register"

    [[hooks.SessionStart.hooks]]
    type = "command"
    command = "${agentbarHook}"
    statusMessage = "tmux-agentbar: SessionStart"

    [[hooks.SessionStart.hooks]]
    type = "command"
    command = "${harnessHook}"
    statusMessage = "tmux-harness: SessionStart"

    [[hooks.SessionStart.hooks]]
    type = "command"
    command = "${lib.getExe agentTmuxContextHook}"
    statusMessage = "Naming tmux window"

    [[hooks.UserPromptSubmit]]
    [[hooks.UserPromptSubmit.hooks]]
    type = "command"
    command = "${lib.getExe agentTmuxContextHook}"
    statusMessage = "Checking tmux window name"

    [[hooks.UserPromptSubmit.hooks]]
    type = "command"
    command = "${aiMemoryHook "user-prompt-submit"}"
    statusMessage = "ai-memory: user prompt submit"

    [[hooks.UserPromptSubmit.hooks]]
    type = "command"
    command = "${agentbarHook}"
    statusMessage = "tmux-agentbar: UserPromptSubmit"

    [[hooks.UserPromptSubmit.hooks]]
    type = "command"
    command = "${harnessHook}"
    statusMessage = "tmux-harness: UserPromptSubmit"

    [[hooks.PreToolUse]]
    matcher = "^Bash$"
    [[hooks.PreToolUse.hooks]]
    type = "command"
    command = "${lib.getExe agentSecretGuard}"
    statusMessage = "Checking for credential leaks"

    [[hooks.PreToolUse]]
    matcher = ""
    [[hooks.PreToolUse.hooks]]
    type = "command"
    command = "${aiMemoryHook "pre-tool-use"}"
    statusMessage = "ai-memory: pre tool use"

    [[hooks.PostToolUse]]
    matcher = ".*"
    [[hooks.PostToolUse.hooks]]
    type = "command"
    command = "${lib.getExe agentSecretScan}"
    statusMessage = "Scanning tool output for credentials"

    [[hooks.PostToolUse.hooks]]
    type = "command"
    command = "${aiMemoryHook "post-tool-use"}"
    statusMessage = "ai-memory: post tool use"

    [[hooks.PostToolUse.hooks]]
    type = "command"
    command = "${concord} inbox drain --from-hook --provider codex --format post-tool-use"
    statusMessage = "Concord: inbox drain (post-tool)"

    [[hooks.PostToolUse.hooks]]
    type = "command"
    command = "${agentbarHook}"
    statusMessage = "tmux-agentbar: PostToolUse"

    [[hooks.PostToolUse.hooks]]
    type = "command"
    command = "${harnessHook}"
    statusMessage = "tmux-harness: PostToolUse"

    [[hooks.PreCompact]]
    [[hooks.PreCompact.hooks]]
    type = "command"
    command = "${aiMemoryHook "pre-compact"}"
    statusMessage = "ai-memory: pre compact"

    [[hooks.Stop]]
    [[hooks.Stop.hooks]]
    type = "command"
    command = "${aiMemoryHook "stop"}"
    statusMessage = "ai-memory: stop"

    [[hooks.Stop.hooks]]
    type = "command"
    command = "${concord} inbox drain --from-hook --provider codex --format stop"
    statusMessage = "Concord: inbox drain"

    [[hooks.Stop.hooks]]
    type = "command"
    command = "${agentbarHook}"
    statusMessage = "tmux-agentbar: Stop"

    [[hooks.Stop.hooks]]
    type = "command"
    command = "${harnessHook}"
    statusMessage = "tmux-harness: Stop"

    [[hooks.SessionEnd]]
    [[hooks.SessionEnd.hooks]]
    type = "command"
    command = "${aiMemoryHook "session-end"}"
    statusMessage = "ai-memory: session end"

    [[hooks.SessionEnd.hooks]]
    type = "command"
    command = "${agentbarHook}"
    statusMessage = "tmux-agentbar: SessionEnd"

    [[hooks.SessionEnd.hooks]]
    type = "command"
    command = "${harnessHook}"
    statusMessage = "tmux-harness: SessionEnd"
  '';
}
