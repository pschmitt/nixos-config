{ lib, pkgs, ... }:
{
  services.kmscon.config = {
    rotate = "right";
    "xkb-keymap" = "${pkgs.custom-keymaps}/share/keymaps/custom/gpdpocket4-de.xkb";
  };

  console.keyMap = lib.mkForce "custom/gpdpocket4-de";

  # In the initrd, bootvine's kmscon would start on the firmware framebuffer
  # (simpledrm) and keep drawing unrotated once amdgpu takes the display
  # over, so the passphrase prompt showed sideways. Start it once the initrd's
  # modules (amdgpu among them) are loaded, so it opens amdgpu with its
  # rotation from the start.
  boot.initrd.systemd.services.bootvine = {
    after = [ "systemd-modules-load.service" ];
    wants = [ "systemd-modules-load.service" ];
  };
}
