# Headless Orca server (orcad) for running workspaces and agents on this host
# without a desktop window, reachable over a private network (NetBird/Tailscale/LAN).
{
  config,
  hostname ? null,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.orca-serve;
in
{
  options.services.orca-serve = {
    enable = lib.mkEnableOption "headless Orca server (orca-ide serve)";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.llm-agents.orca;
      defaultText = lib.literalExpression "pkgs.llm-agents.orca";
      description = "Orca package providing the orca-ide CLI and headless server.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 6768;
      description = "TCP port for the Orca remote server.";
    };

    bind = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional literal IP address to bind to. Null binds all interfaces.";
    };

    pairingAddress = lib.mkOption {
      type = lib.types.str;
      default = if hostname != null then "${hostname}.${config.domains.netbird}" else "127.0.0.1";
      defaultText = lib.literalExpression ''
        if hostname != null then "''${hostname}.''${config.domains.netbird}" else "127.0.0.1"
      '';
      description = "Address embedded in pairing links for remote clients.";
    };

    claudeConfigDir = lib.mkOption {
      type = lib.types.str;
      default = config.home.sessionVariables.CLAUDE_CONFIG_DIR or "${config.xdg.configHome}/claude";
      defaultText = lib.literalExpression ''
        config.home.sessionVariables.CLAUDE_CONFIG_DIR or "''${config.xdg.configHome}/claude"
      '';
      description = "CLAUDE_CONFIG_DIR exported to orca-serve (e.g. claude-auto).";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ cfg.package ];

    systemd.user.services.orca-serve = {
      Unit = {
        Description = "Headless Orca server (orca-ide serve)";
        After = [ "network-online.target" ];
        Wants = [ "network-online.target" ];
      };
      Service = {
        Type = "simple";
        Environment = [
          "CLAUDE_CONFIG_DIR=${cfg.claudeConfigDir}"
          "CODEX_HOME=${config.home.sessionVariables.CODEX_HOME or "${config.xdg.configHome}/codex"}"
        ];
        ExecStart = lib.concatStringsSep " " (
          [
            (lib.getExe cfg.package)
            "serve"
            "--port"
            (toString cfg.port)
            "--pairing-address"
            (lib.escapeShellArg cfg.pairingAddress)
            "--refuse-public"
          ]
          ++ lib.optionals (cfg.bind != null) [
            "--bind"
            (lib.escapeShellArg cfg.bind)
          ]
        );
        Restart = "on-failure";
        RestartSec = "5s";
        WorkingDirectory = config.home.homeDirectory;
      };
      Install.WantedBy = [ "default.target" ];
    };
  };
}
