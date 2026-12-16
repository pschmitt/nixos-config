# Host daemon of the Moshi phone terminal (https://getmoshi.app) and the agent
# hooks that report to it, as `moshi-hook install` would write them. Pairing is
# manual, once: `moshi-hook host setup` (SSH/Mosh access) or `moshi-hook pair`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  moshiHook = lib.getExe pkgs.moshi-hook;
  codexHook = event: ''

    [[hooks.${event}]]
    [[hooks.${event}.hooks]]
    type = "command"
    command = "${moshiHook} codex-hook"
    statusMessage = "Moshi: ${event}"
  '';
in
{
  # Codex: managed hooks need no per-user trust prompt.
  environment.etc."codex/requirements.toml".text = lib.mkAfter (
    lib.concatMapStrings codexHook [
      "SessionStart"
      "UserPromptSubmit"
      "PermissionRequest"
      "Stop"
    ]
  );

  home-manager.users.${config.mainUser.username} =
    { config, ... }:
    let
      hook = async: {
        type = "command";
        command = "'${moshiHook}' claude-hook";
        inherit async;
      };
      always = [ { hooks = [ (hook true) ]; } ];
      on = map (matcher: {
        inherit matcher;
        hooks = [ (hook true) ];
      });
    in
    {
      home.packages = [ pkgs.moshi-hook ];

      # claude-work and claude-auto build their settings from these too.
      programs.claude-code.settings.hooks = {
        SessionStart = always;
        UserPromptSubmit = always;
        Stop = always;
        SessionEnd = always;
        Notification = on [ "permission_prompt" ];
        PreToolUse = on [
          "AskUserQuestion"
          "ExitPlanMode"
        ];
        PostToolUse = on [
          "AskUserQuestion"
          "ExitPlanMode"
        ];
        # Waits for the answer from the phone.
        PermissionRequest = [ { hooks = [ (hook false) ]; } ];
      };

      systemd.user.services.moshi-hook = {
        Unit = {
          Description = "Moshi host daemon";
          After = [ "network-online.target" ];
          Wants = [ "network-online.target" ];
        };
        Service = {
          # It finds tmux, git and the agent CLIs on PATH.
          Environment = [
            "PATH=${config.home.profileDirectory}/bin:/run/current-system/sw/bin"
            "CLAUDE_CONFIG_DIR=${config.programs.claude-code.configDir}"
            "CODEX_HOME=${config.xdg.configHome}/codex"
          ];
          # Updates come from Nix.
          ExecStartPre = "${moshiHook} set auto-update off";
          ExecStart = "${moshiHook} serve";
          Restart = "on-failure";
          RestartSec = "5s";
        };
        Install.WantedBy = [ "default.target" ];
      };
    };
}
