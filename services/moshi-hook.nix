# Host daemon of the Moshi phone terminal (https://getmoshi.app). Pairing is
# manual, once: `moshi-hook host setup` (SSH/Mosh access) and, for agent
# notifications, `moshi-hook pair` plus `moshi-hook install`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  moshiHook = lib.getExe pkgs.moshi-hook;
in
{
  home.packages = [ pkgs.moshi-hook ];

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
      ];
      # Updates come from Nix.
      ExecStartPre = "${moshiHook} set auto-update off";
      ExecStart = "${moshiHook} serve";
      Restart = "on-failure";
      RestartSec = "5s";
    };
    Install.WantedBy = [ "default.target" ];
  };
}
