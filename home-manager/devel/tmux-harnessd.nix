# TermuxPP Chat View host daemon: streams Claude Code, Codex, Antigravity, and
# OpenCode transcripts from local tmux panes over loopback HTTP/WS (tunneled over SSH).
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  tppChatd = lib.getExe inputs.termuxpp.packages.${pkgs.stdenv.hostPlatform.system}.tpp-chatd;
in
{
  systemd.user.services.tpp-chatd = {
    Unit = {
      Description = "TermuxPP Chat View host daemon";
      After = [ "network.target" ];
    };
    Service = {
      Environment = [
        "TMUX_TMPDIR=%t"
        "PATH=${config.home.profileDirectory}/bin:/run/current-system/sw/bin"
      ];
      ExecStart = "${tppChatd} --listen 127.0.0.1:7502";
      Restart = "on-failure";
      RestartSec = "5s";
    };
    Install.WantedBy = [ "default.target" ];
  };
}
