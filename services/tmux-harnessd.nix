# tmux-harnessd: the agent daemon of the default tmux server. Serves the
# TermuxPP Chat View on a Unix socket only
# ($XDG_RUNTIME_DIR/tmux-harness/default.sock); the phone forwards it over SSH
# (home-manager/termuxpp).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  tmuxHarnessd = lib.getExe' pkgs.tmux-harness "tmux-harnessd";
in
{
  home-manager.users.${config.mainUser.username} =
    { config, ... }:
    {
      systemd.user.services.tmux-harnessd = {
        Unit = {
          Description = "tmux-harness agent daemon";
          After = [ "network.target" ];
        };
        Service = {
          Environment = [
            "TMUX_TMPDIR=%t"
            "PATH=${config.home.profileDirectory}/bin:/run/current-system/sw/bin"
          ];
          ExecStart = tmuxHarnessd;
          Restart = "on-failure";
          RestartSec = "5s";
          # Growing pauses when it keeps ending (it exits when its registry breaks)
          RestartSteps = 5;
          RestartMaxDelaySec = "1min";
        };
        Install.WantedBy = [ "default.target" ];
      };
    };
}
