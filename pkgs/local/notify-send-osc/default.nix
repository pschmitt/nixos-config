# notify-send stand-in for headless hosts: emits a kitty OSC 99
# terminal notification (DCS-wrapped when the terminal is a tmux pane,
# detected from the pty rather than the TMUX env var, which wrappers
# strip) instead of talking to a notification daemon, so scripts like
# xcp keep working on servers without libnotify. Takes libnotify's
# notify-send flags.
{
  lib,
  coreutils,
  librsvg,
  writeShellApplication,
}:
writeShellApplication {
  name = "notify-send";
  runtimeInputs = [
    coreutils
    librsvg
  ];
  text = builtins.readFile ./notify-send-osc.sh;
  meta = {
    description = "notify-send that renders OSC 99 (kitty) terminal notifications";
    platforms = lib.platforms.unix;
    mainProgram = "notify-send";
  };
}
