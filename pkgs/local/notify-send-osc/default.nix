# notify-send stand-in for headless hosts: emits an OSC 99 terminal
# notification (DCS-wrapped when inside tmux) instead of talking to a
# notification daemon, so scripts like xcp keep working on servers
# without libnotify.
{
  lib,
  coreutils,
  writeShellApplication,
}:
writeShellApplication {
  name = "notify-send";
  runtimeInputs = [ coreutils ];
  text = builtins.readFile ./notify-send-osc.sh;
  meta = {
    description = "notify-send that renders OSC 99 terminal notifications";
    platforms = lib.platforms.unix;
    mainProgram = "notify-send";
  };
}
