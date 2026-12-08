# Super+V push-to-talk for a dictation app, shared by handy.nix,
# vocalinux.nix and tuxtalk.nix: pauses media and the meeting mic
# while the key is held (scripts/dictation-ptt.sh).
#
# Usage: wayland.windowManager.hyprland.settings.bind =
#   import ./dictation-ptt.nix { inherit lib pkgs; } {
#     start = "${app} --start";
#     stop = "${app} --stop";
#   };
{ lib, pkgs }:
let
  h = import ./hyprland/lua-helpers.nix { inherit lib; };
  ptt = lib.getExe (
    pkgs.writeShellApplication {
      name = "dictation-ptt";
      runtimeInputs = [
        pkgs.playerctl
        pkgs.jq
        pkgs.pipewire # pw-dump, pw-metadata
        pkgs.wireplumber # wpctl
      ];
      text = builtins.readFile ./scripts/dictation-ptt.sh;
    }
  );
in
{ start, stop }:
[
  (h.execBind "SUPER + V" "${ptt} start ${start}")
  (h.bindOpts "SUPER + V" (h.exec "${ptt} stop ${stop}") { release = true; })
]
