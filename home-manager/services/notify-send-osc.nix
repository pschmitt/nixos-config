# Headless notify-send: install the OSC 99 shim so tools that call
# notify-send (xcp, …) notify the outer terminal instead of failing
# with "command not found". Only enable on hosts without libnotify.
{ pkgs, ... }:
{
  home.packages = [ pkgs.notify-send-osc ];
}
