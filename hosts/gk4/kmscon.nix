{ lib, pkgs, ... }:
{
  services.kmscon.config = {
    # The panel is mounted in portrait. kmscon 10 calls the orientation
    # `screen` (normal, left, upside-down, right); it rejects `rotate`.
    screen = "right";
    "xkb-keymap" = "${pkgs.custom-keymaps}/share/keymaps/custom/gpdpocket4-de.xkb";
  };

  console.keyMap = lib.mkForce "custom/gpdpocket4-de";

  # In the initrd, start bootvine's kmscon once amdgpu is loaded, so it opens
  # the panel through amdgpu rather than the firmware framebuffer (simpledrm)
  # that amdgpu replaces a few seconds later.
  boot.initrd.systemd.services.bootvine = {
    after = [ "systemd-modules-load.service" ];
    wants = [ "systemd-modules-load.service" ];
  };
}
