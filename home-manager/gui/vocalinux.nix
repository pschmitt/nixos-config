# Vocalinux: offline speech-to-text (whisper.cpp), https://vocalinux.com.
# Trial replacement for Handy (./handy.nix).
# Hold Super+V, speak, release: the text is typed at the cursor.
#
# Hyprland drives it over D-Bus (`vocalinux --start/--stop`), so its own
# evdev shortcut backend stays off (disable_internal_hotkey below). Model, microphone and the rest live in
# ~/.config/vocalinux/config.json, managed from its Settings window.
{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # Upstream's package lacks the GtkLayerShell typelib, so the dictation
  # overlay fell back to a plain (empty, bordered) window on Hyprland.
  vocalinux =
    inputs.vocalinux.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs
      (old: {
        buildInputs = old.buildInputs ++ [ pkgs.gtk-layer-shell ];
      });

  # Merged into Vocalinux's own config.json on every service start (it fills
  # in its defaults for everything missing); the rest stays editable in its
  # Settings window.
  settings = {
    # Our user is in the "input" group, so its evdev listener would start
    # and claim Right Alt (AltGr on German layouts). Hyprland triggers it.
    shortcuts.disable_internal_hotkey = true;
  };

  applySettings = pkgs.writeShellApplication {
    name = "vocalinux-apply-settings";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      dir="''${XDG_CONFIG_HOME:-$HOME/.config}/vocalinux"
      store="$dir/config.json"
      mkdir -p "$dir"
      [[ -f "$store" ]] || printf '{}\n' > "$store"
      tmp="$(mktemp "$store.XXXXXX")"
      jq --argjson s ${lib.escapeShellArg (builtins.toJSON settings)} \
        '. * $s' "$store" > "$tmp"
      mv "$tmp" "$store"
    '';
  };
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
      X-Restart-Triggers = [ applySettings ];
    };
    Service = {
      ExecStartPre = lib.getExe applySettings;
      ExecStart = "${lib.getExe vocalinux} --start-minimized";
      # Record the denoised mic, not the default source (the meeting mic,
      # which dictation push-to-talk silences). Playback falls back to the
      # default sink. Works for ALSA (PortAudio) and PipeWire clients.
      Environment = [ "PIPEWIRE_NODE=rnnoise_source" ];
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # Push-to-talk: start on press, stop on release.
  wayland.windowManager.hyprland.settings.bind = import ./dictation-ptt.nix { inherit lib pkgs; } {
    start = "${lib.getExe vocalinux} --start";
    stop = "${lib.getExe vocalinux} --stop";
  };
}
