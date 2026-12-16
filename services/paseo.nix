# Paseo daemon with the Mux plugin: chat from the phone with the agents running
# in this user's tmux panes. Listens on localhost only; pair a phone with
# `paseo daemon pair`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.paseo;

  home = "${config.xdg.configHome}/paseo";
  muxDir = "${home}/nix-plugins/paseo-mux";

  # The CLI finds the daemon and its credential through PASEO_HOME. A wrapper
  # also covers shells that were open before the switch.
  cli = pkgs.symlinkJoin {
    name = "paseo-${cfg.package.version}";
    paths = [ cfg.package ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram "$out/bin/paseo" --set-default PASEO_HOME ${lib.escapeShellArg home}
    '';
  };

  overrides = (pkgs.formats.json { }).generate "paseo-config.json" {
    daemon = {
      listen = "127.0.0.1:${toString cfg.port}";
      relay.enabled = cfg.relay.enable;
      # Its usage polling reads the agent CLIs' OAuth credentials.
      usage.enabled = false;
      # Other Host headers than localhost and IP addresses are refused.
      inherit (cfg) hostnames;
    };
    features.webUi.enabled = cfg.webUi.enable;
    pluginsEnabled = true;
    plugins.paseo-mux = {
      source = "directory";
      path = muxDir;
      enabled = cfg.mux.enable;
    };
  };

  applyConfig = pkgs.writeShellApplication {
    name = "paseo-apply-config";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = builtins.readFile ./scripts/paseo-config.sh;
  };
in
{
  options.services.paseo = {
    enable = lib.mkEnableOption "Paseo daemon (remote control for coding agents)";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.llm-agents.paseo;
      defaultText = lib.literalExpression "pkgs.llm-agents.paseo";
      description = "Package providing the paseo CLI and daemon.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 6767;
      description = "Localhost TCP port of the daemon.";
    };

    relay.enable = lib.mkEnableOption ''
      Paseo's end-to-end encrypted relay, to reach the daemon from a paired
      phone. Anyone holding a pairing link can run commands as this user
    '';

    webUi.enable = lib.mkEnableOption ''
      the browser app on the daemon's port. It has no sign-in of its own here:
      only publish it behind one
    '';

    hostnames = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Additional Host headers the daemon accepts, for a reverse proxy.";
    };

    mux.enable = lib.mkEnableOption "the Mux plugin for tmux panes" // {
      default = true;
    };

    muxPackage = lib.mkOption {
      type = lib.types.package;
      default = pkgs.paseo-mux;
      defaultText = lib.literalExpression "pkgs.paseo-mux";
      description = "Mux plugin directory loaded by the daemon.";
    };

    claudeConfigDir = lib.mkOption {
      type = lib.types.str;
      default = config.home.sessionVariables.CLAUDE_CONFIG_DIR or "${config.xdg.configHome}/claude";
      defaultText = lib.literalExpression ''
        config.home.sessionVariables.CLAUDE_CONFIG_DIR or "''${config.xdg.configHome}/claude"
      '';
      description = "CLAUDE_CONFIG_DIR the daemon and Mux read transcripts from.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ cli ];

    systemd.user.services.paseo = {
      Unit = {
        Description = "Paseo daemon";
        After = [ "network-online.target" ];
        Wants = [ "network-online.target" ];
      };
      Service = {
        Type = "simple";
        Environment = [
          "PASEO_HOME=${home}"
          "CLAUDE_CONFIG_DIR=${cfg.claudeConfigDir}"
          "CODEX_HOME=${config.home.sessionVariables.CODEX_HOME or "${config.xdg.configHome}/codex"}"
          # Where tmux keeps its sockets on NixOS (programs.tmux.secureSocket).
          "TMUX_TMPDIR=%t"
        ];
        ExecStartPre = "${lib.getExe applyConfig} ${overrides} ${cfg.muxPackage} ${muxDir}";
        ExecStart = "${lib.getExe cfg.package} daemon run";
        Restart = "on-failure";
        RestartSec = "5s";
        WorkingDirectory = config.home.homeDirectory;
      };
      Install.WantedBy = [ "default.target" ];
    };
  };
}
