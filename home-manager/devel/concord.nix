{
  config,
  lib,
  pkgs,
  ...
}:
let
  concord = lib.getExe' pkgs.concord-mcp "concord";
  concordMcp = lib.getExe' pkgs.concord-mcp "concord-mcp";

  # Mirrors what `concord setup --global` writes, minus the imperative parts:
  # user-level MCP (see ai.nix), lifecycle hooks that deliver messages from
  # other agents, and global mode itself (no per-repo files, state in
  # $XDG_DATA_HOME/concord/global.db).
  mcpFor = kind: {
    command = concordMcp;
    env.CONCORD_AGENT_KIND = kind;
  };

  copilotHook = event: timeout: {
    type = "command";
    bash = "${concord} hook ${event} --client copilot-cli";
    powershell = "${concord} hook ${event} --client copilot-cli";
    timeoutSec = timeout;
  };

  # agy runs PreInvocation before every model call, and each run costs a round
  # trip to Concord Cloud (1s and up). Only check for messages on the first call
  # of a turn (invocationNum restarts at 0 each turn); the Stop hook delivers
  # what arrives later. A payload without the field still runs the hook.
  agyPreInvocation = pkgs.writeShellApplication {
    name = "concord-agy-pre-invocation";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      payload="$(cat)"

      if jq -e '(.invocationNum // 0) > 0' <<<"$payload" &>/dev/null
      then
        printf '%s\n' '{"injectSteps":[]}'
        exit 0
      fi

      exec ${concord} hook pre-invocation --client antigravity <<<"$payload"
    '';
  };
in
{
  # The patched package keeps its user-level state in $XDG_DATA_HOME/concord.
  # config.json must stay writable (`concord cloud login` records the machine
  # link in it), so it is merged into rather than symlinked from the store.
  home.activation.concordConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    file="${config.xdg.dataHome}/concord/config.json"
    run mkdir -p "$(dirname "$file")"
    if [ -L "$file" ]; then
      current="$(cat "$file")"
      run rm -f "$file"
    elif [ -f "$file" ]; then
      current="$(cat "$file")"
    else
      current='{}'
    fi
    merged="$(${lib.getExe pkgs.jq} '. + {globalMode: true} | .globalRegistrations //= []' <<<"$current")"
    if [ -z "''${DRY_RUN:-}" ]; then
      (umask 077; printf '%s\n' "$merged" >"$file")
    fi
  '';

  # COPILOT_HOME is ~/.config/copilot.
  xdg.configFile."copilot/hooks/concord.json".text = builtins.toJSON {
    version = 1;
    hooks = {
      sessionStart = [ (copilotHook "session-start" 10) ];
      postToolUse = [ (copilotHook "post-tool-use" 5) ];
      agentStop = [ (copilotHook "stop" 5) ];
    };
  };

  # A reboot kills every agent session, but their claims stay `active` in
  # Concord and keep blocking other agents; nobody is left to release them.
  # Once per boot, release the claims of every workspace that nothing touched
  # since boot (the released tasks stay visible as `proposed`). An agent seen
  # after the boot, or a task updated since, is left alone, so it does not
  # matter that this runs at the first login rather than at boot.
  # A machine linked to Concord Cloud keeps its claims there, and its CLI has
  # no `release` (that is a local patch, pkgs/concord-mcp): nothing to do.
  systemd.user.services.concord-boot-cleanup = {
    Unit.Description = "Release Concord claims left behind by agents killed in the last reboot";
    Service = {
      Type = "oneshot";
      WorkingDirectory = "%h";
      ExecStart = pkgs.writeShellScript "concord-boot-cleanup" ''
        if ${concord} cloud status --json | ${lib.getExe pkgs.jq} -e '.linked == true' >/dev/null
        then
          echo "linked to Concord Cloud: claims live there, nothing to release locally"
          exit 0
        fi
        exec ${concord} release --stale-since-boot
      '';
    };
    Install.WantedBy = [ "default.target" ];
  };

  programs = {
    # Per-agent identity: stops the MCP process from inheriting a parent
    # terminal's session variables (e.g. CLAUDE_CODE_SESSION_ID).
    antigravity-cli = {
      mcpServers.concord = mcpFor "antigravity";
      # The hooks call Concord Cloud, which now and then takes more than 5s;
      # agy drops the output of a hook that times out.
      hooks.concord = {
        SessionStart = [ { command = "${concord} hook session-start --client antigravity"; } ];
        PreInvocation = [
          {
            command = lib.getExe agyPreInvocation;
            timeout = 15;
          }
        ];
        Stop = [
          {
            command = "${concord} hook stop --client antigravity";
            timeout = 15;
          }
        ];
      };
    };

    github-copilot-cli.mcpServers.concord = mcpFor "copilot-cli" // {
      type = "local";
      tools = [ "*" ];
    };

    # OpenCode sends its session id in each MCP request's metadata, not in the
    # server's environment. Concord only reads that metadata when
    # CONCORD_AGENT_KIND=opencode (what `concord setup` writes); without it
    # every start_work fails with "Concord cannot tell which session you are".
    # Settings win over the shared programs.mcp.servers.concord entry, which
    # must stay kind-less for the other harnesses.
    opencode.settings.mcp.concord = {
      type = "local";
      command = [ concordMcp ];
      environment.CONCORD_AGENT_KIND = "opencode";
    };

    # Codex hooks are managed in modules/codex-managed-hooks.nix.
  };
}
