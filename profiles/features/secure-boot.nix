# Secure Boot with Lanzaboote: signed systemd-boot, kernel and initrd stubs
# instead of plain systemd-boot. It makes PCR 7 meaningful for the
# luks-ssh-unlock TPM gate (a replaced boot loader or kernel no longer boots).
#
# Safe to deploy before any key exists: the first boot generates the keys
# (sbctl, /var/lib/sbctl) and stages them on the ESP; until then artifacts are
# installed unsigned. systemd-boot enrolls the staged keys only while the
# firmware is in Setup Mode, so nothing changes in the firmware until that is
# done by hand. Rollout per host:
#
#   1. Deploy, reboot once; check `sbctl status` and that
#      prepare-sb-auto-enroll.service succeeded.
#   2. In the firmware: clear the Secure Boot keys (Setup Mode) and turn
#      Secure Boot on; boot. systemd-boot enrolls PK, KEK and db (plus the
#      Microsoft keys, which signed option ROMs such as GPU firmware need).
#   3. `bootctl status` shows "Secure Boot: enabled (user)".
#
# Back up /var/lib/sbctl: without its db key no new generation can be signed.
{
  inputs,
  lib,
  pkgs,
  ...
}:
{
  imports = [ inputs.lanzaboote.nixosModules.lanzaboote ];

  boot = {
    # Lanzaboote installs its own systemd-boot; the plain one, its
    # netboot.xyz entry and any extra entries are not installed. Their EFI
    # binaries would be unsigned and refused under Secure Boot anyway.
    loader.systemd-boot.enable = lib.mkForce false;

    lanzaboote = {
      enable = true;
      pkiBundle = "/var/lib/sbctl";
      # configurationLimit follows boot.loader.systemd-boot.configurationLimit.
      autoGenerateKeys.enable = true;
      autoEnrollKeys.enable = true;
    };
  };

  # sbctl status / verify, to follow the rollout.
  environment.systemPackages = [ pkgs.sbctl ];
}
