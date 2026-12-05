# Handy: offline speech-to-text (Whisper/Parakeet), https://handy.computer.
# Hold Super+V, speak, release: the text is pasted at the cursor.
# Model, language and post-processing are set in Handy's own settings
# window (state in ~/.local/share/com.pais.handy/).
{
  lib,
  pkgs,
  ...
}:
let
  h = import ./hyprland/lua-helpers.nix { inherit lib; };
  handy = lib.getExe pkgs.handy;
  toggle = "${handy} --toggle-transcription";
in
{
  home.packages = [ pkgs.handy ];

  systemd.user.services.handy = {
    Unit = {
      Description = "Handy speech-to-text";
      Documentation = "https://handy.computer";
      After = [ "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = "${handy} --start-hidden";
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # Wayland has no global shortcuts for Handy; drive it from Hyprland.
  # Push-to-talk: toggle on press, toggle again on release.
  wayland.windowManager.hyprland.settings.bind = [
    (h.execBind "SUPER + V" toggle)
    (h.bindOpts "SUPER + V" (h.exec toggle) { release = true; })
  ];
}
