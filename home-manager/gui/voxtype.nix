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
in
{
  imports = [ inputs.voxtype.homeManagerModules.default ];

  programs.voxtype = {
    enable = true;
    # Vulkan runs whisper on the integrated GPU.
    package = pkgs.voxtype-vulkan;
    # Multilingual (German + English); turbo is near large-v3 quality at a
    # fraction of the cost.
    model.name = "large-v3-turbo";
    service.enable = true;
    settings = {
      # Hyprland binds below handle the hotkey; evdev would need the input group.
      hotkey.enabled = false;
      whisper.language = "auto";
      audio.pause_media = true;
      output = {
        mode = "type";
        fallback_to_clipboard = true;
      };
    };
  };

  wayland.windowManager.hyprland.settings.bind = [
    (h.execBind "SUPER + V" "${voxtype} record start")
    (h.bindOpts "SUPER + V" (h.exec "${voxtype} record stop") { release = true; })
  ];
}
