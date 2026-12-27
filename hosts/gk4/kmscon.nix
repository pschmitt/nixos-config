{ lib, pkgs, ... }:
{
  services.kmscon.config = {
    # The panel is mounted in portrait. kmscon 10 calls the orientation
    # `screen` (normal, left, upside-down, right); it rejects `rotate`.
    screen = "right";
    "xkb-keymap" = "${pkgs.custom-keymaps}/share/keymaps/custom/gpdpocket4-de.xkb";
  };

  console.keyMap = lib.mkForce "custom/gpdpocket4-de";
}
