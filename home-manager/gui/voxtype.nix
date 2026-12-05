# Voxtype: local push-to-talk dictation (whisper.cpp) for Wayland.
# Hold Super+V, speak, release: the text is typed at the cursor.
{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  h = import ./hyprland/lua-helpers.nix { inherit lib; };
  voxtype = lib.getExe pkgs.voxtype-vulkan;
  submap = name: "hyprctl dispatch 'hl.dsp.submap(\"${name}\")'";
  start = h.execBind "SUPER + V" "${voxtype} record start";
  stop = h.bindOpts "SUPER + V" (h.exec "${voxtype} record stop") { release = true; };
  reset = combo: h.bind combo ''hl.dsp.submap("reset")'';
  cancel = combo: h.execBind combo "${voxtype} record cancel; ${submap "reset"}";
in
{
  imports = [ inputs.voxtype.homeManagerModules.default ];

  programs.voxtype = {
    enable = true;
    # Vulkan runs whisper on the integrated GPU.
    package = pkgs.voxtype-vulkan;
    # Turbo is near large-v3 quality at a fraction of the cost; the
    # multilingual model still handles the odd German dictation via
    # whisper.language.
    model.name = "large-v3-turbo";
    service.enable = true;
    settings = {
      # Hyprland binds below handle the hotkey; evdev would need the input group.
      hotkey.enabled = false;
      whisper = {
        # Mostly English; auto-detection turned short clips into Russian.
        language = "en";
        flash_attention = true;
      };
      audio = {
        pause_media = true;
        # Holding the key is cue enough; no beeps.
        feedback.enabled = false;
      };
      # The nixpkgs package ships neither the GTK4 OSD nor the Quickshell
      # QML, so the OSD would only crash-loop. Feedback: the transcription
      # notification.
      osd.enabled = false;
      output = {
        mode = "type";
        fallback_to_clipboard = true;
        # Upstream's compositor integration (`voxtype setup compositor`):
        # while recording, Escape/F12 cancel; while typing, a bind-less
        # submap keeps a still-held Super from turning text into shortcuts.
        pre_recording_command = submap "voxtype_recording";
        pre_output_command = submap "voxtype_suppress";
        post_output_command = submap "reset";
      };
    };
  };

  # Push-to-talk: hold Super+V, speak, release.
  wayland.windowManager.hyprland = {
    settings.bind = [
      start
      stop
    ];
    submaps = {
      # Binds are per submap, so the release bind must live here too. It
      # also leaves the submap: no-speech results never reach
      # post_output_command and would otherwise strand us here.
      voxtype_recording.settings.bind = [
        (h.bindOpts "SUPER + V" (h.exec "${voxtype} record stop; ${submap "reset"}") { release = true; })
        (cancel "escape")
        (cancel "F12")
      ];
      # Never bind Escape here (wtype output breaks); F12 is the way out
      # if voxtype dies mid-output.
      voxtype_suppress.settings.bind = [ (reset "F12") ];
    };
  };
}
