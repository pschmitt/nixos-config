# Secure Boot with Lanzaboote: signed systemd-boot, kernel and initrd stubs
# instead of plain systemd-boot. It makes PCR 7 meaningful for the
# luks-ssh-unlock TPM gate (a replaced boot loader or kernel no longer boots).
#
# Rollout per host (done on gk4 first):
#
#   1. Create the keys before the first deploy, so the first install can sign:
#      `sudo nix shell nixpkgs#sbctl -c sbctl create-keys` (/var/lib/sbctl).
#      Back up /var/lib/sbctl (rbw): without its db key no new generation can
#      be signed.
#   2. Deploy and reboot once; `sbctl verify` shows the artifacts signed and
#      the keys are staged in /boot/loader/keys/auto.
#   3. In the firmware (Security, Secure Boot, mode Custom): disable "Factory
#      Key Provision" first, or the firmware puts its own keys back, then
#      "Reset To Setup Mode" / delete all Secure Boot variables. Save and boot:
#      systemd-boot enrolls PK, KEK and db (plus the Microsoft keys, which
#      signed option ROMs such as GPU firmware need) and reboots.
#   4. Secure Boot can only be turned on once a PK is enrolled: back into the
#      firmware (`systemctl reboot --firmware-setup`) and enable it.
#   5. `bootctl status` shows "Secure Boot: enabled (user)".
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.boot.lanzaboote;
in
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

  # fwupd runs its EFI app (which applies UEFI capsule updates on the next
  # boot) from /run/fwupd-efi, see the nixpkgs fwupd module, and prefers a
  # signed copy next to it. Under Secure Boot the firmware only starts it
  # signed, so sign it with the db key. Re-run when fwupd-efi changes.
  systemd.services.fwupd-efi-sign = lib.mkIf config.services.fwupd.enable {
    description = "Sign fwupd's EFI app for Secure Boot";
    wantedBy = [
      "multi-user.target"
      "fwupd.service"
    ];
    before = [ "fwupd.service" ];
    after = [
      "systemd-tmpfiles-setup.service"
      "systemd-tmpfiles-resetup.service"
      "generate-sb-keys.service"
    ];
    restartTriggers = [ config.services.fwupd.package.fwupd-efi ];
    unitConfig.ConditionPathExists = cfg.privateKeyFile;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      # The directory comes from a tmpfiles rule that may not have run yet.
      ${config.systemd.package}/bin/systemd-tmpfiles --create --prefix=/run/fwupd-efi
      shopt -s nullglob
      for app in /run/fwupd-efi/fwupd*.efi; do
        ${pkgs.sbsigntool}/bin/sbsign --key ${cfg.privateKeyFile} \
          --cert ${cfg.publicKeyFile} --output "$app.signed" "$app"
      done
    '';
  };

  # sbctl status / verify, to follow the rollout.
  environment.systemPackages = [ pkgs.sbctl ];
}
