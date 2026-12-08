# Vocalinux: offline speech-to-text (whisper.cpp), https://vocalinux.com.
# Trial replacement for Handy (./handy.nix).
# Hold Super+V, speak, release: the text is typed at the cursor.
#
# Hyprland drives it over D-Bus (`vocalinux --start/--stop`), so its own
# evdev shortcut backend (which needs the "input" group, i.e. read access
# to every keyboard) stays unused. Model, microphone and the rest live in
# ~/.config/vocalinux/config.json, managed from its Settings window.
{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  h = import ./hyprland/lua-helpers.nix { inherit lib; };
  vocalinux = inputs.vocalinux.packages.${pkgs.stdenv.hostPlatform.system}.default;
  # Pauses playing media while the key is held, resumes it on release.
  ptt = lib.getExe (
    pkgs.writeShellApplication {
      name = "vocalinux-ptt";
      runtimeInputs = [
        vocalinux
        pkgs.playerctl
      ];
      text = builtins.readFile ./scripts/vocalinux-ptt.sh;
    }
  );
in
{
  imports = [ inputs.vocalinux.homeManagerModules.default ];

  programs.vocalinux = {
    enable = true;
    package = vocalinux;
  };

  # Upstream only offers XDG autostart; a user service restarts on failure.
  systemd.user.services.vocalinux = {
    Unit = {
      Description = "Vocalinux speech-to-text";
      Documentation = "https://github.com/VocaHQ/vocalinux";
      After = [ "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = "${lib.getExe vocalinux} --start-minimized";
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # Push-to-talk: start on press, stop on release.
  wayland.windowManager.hyprland.settings.bind = [
    (h.execBind "SUPER + V" "${ptt} start")
    (h.bindOpts "SUPER + V" (h.exec "${ptt} stop") { release = true; })
  ];
}
