# TuxTalk: offline push-to-talk dictation (Parakeet/Whisper),
# https://github.com/ronb1964/TuxTalk. Trial replacement for Handy (./handy.nix).
# Hold Super+V, speak, release: the text is typed at the cursor.
#
# Wraps the upstream AppImage (nixpkgs lacks text2num for a source build).
# Hyprland drives it over D-Bus (`tuxtalk --start/--stop`), so upstream's
# root "tuxtalk-hotkeys" helper service is not needed. Typing still needs
# write access to /dev/uinput: hardware.uinput.enable plus the "uinput"
# group for the user on the NixOS side.
{
  lib,
  pkgs,
  ...
}:
let
  pname = "tuxtalk";
  version = "0.26.0";

  extracted = pkgs.appimageTools.extract {
    inherit pname version;
    src = pkgs.fetchurl {
      url = "https://github.com/ronb1964/TuxTalk/releases/download/v${version}/TuxTalk-v${version}-x86_64.AppImage";
      hash = "sha256-akDXj5NxzLCxeDtW1VByZvDN+UnakrLrksRus/2Dfyo=";
    };
  };

  # TuxTalk pastes with Ctrl+Shift+V only into window classes it knows as
  # terminals (exact match, no setting); our kitty classes got Ctrl+V,
  # which zsh reads as quoted-insert and shows as "^".
  patched = pkgs.runCommand "${pname}-${version}-patched" { } ''
    cp -r ${extracted} $out
    chmod -R u+w $out
    f="$(find $out -path '*/tuxtalk/window_classes.py' -print -quit)"
    substituteInPlace "$f" \
      --replace-fail '"kitty",' '"kitty", "kitty-tmux", "kitty-scratchpad",'
    find "$(dirname "$f")" -name 'window_classes.*.pyc' -delete
  '';

  tuxtalk = pkgs.appimageTools.wrapAppImage {
    inherit pname version;
    src = patched;
    meta = {
      description = "Offline push-to-talk dictation for Linux";
      homepage = "https://github.com/ronb1964/TuxTalk";
      license = lib.licenses.mit;
      platforms = [ "x86_64-linux" ];
      mainProgram = "tuxtalk";
      sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    };
  };
in
{
  home.packages = [ tuxtalk ];

  systemd.user.services.tuxtalk = {
    Unit = {
      Description = "TuxTalk dictation";
      Documentation = "https://github.com/ronb1964/TuxTalk";
      After = [ "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = lib.getExe tuxtalk;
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
    start = "${lib.getExe tuxtalk} --start";
    stop = "${lib.getExe tuxtalk} --stop";
  };
}
