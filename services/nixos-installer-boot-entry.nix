# A rescue entry in the boot menu: the graphical NixOS installer, booted from
# its ISO on the ESP. Plain systemd-boot installs it with its extraEntries and
# extraFiles; Lanzaboote has neither, so with Lanzaboote a oneshot service
# installs the same files and signs the installer kernel with the Secure Boot
# db key (once the keys exist), so the entry still boots with Secure Boot on.
# Its initrd is not verified (a Type 1 entry), unlike Lanzaboote's own entries.
{
  config,
  lib,
  outputs,
  pkgs,
  ...
}:
let
  isoCfg = outputs.nixosConfigurations.iso-graphical;
  inherit (isoCfg.config.system.build) isoImage;
  isoSystem = isoCfg.config.system.build.toplevel;
  isoKernel = "${isoCfg.config.system.build.kernel}/bzImage";
  isoInitrd = "${isoCfg.config.system.build.initialRamdisk}/initrd";
  isoInstallerFileName = "nixos-installer-graphical.iso";
  isoInstallerPath = "${isoImage}/iso/${isoImage.isoName}";
  isoKernelParams = isoCfg.config.boot.kernelParams or [ ];
  isoOptions = lib.concatStringsSep " " (
    [
      "systemConfig=${isoSystem}"
      "init=${isoSystem}/init"
      "findiso=/EFI/nixos-installer/${isoInstallerFileName}"
    ]
    ++ isoKernelParams
  );
  isoRelease =
    if
      isoCfg.config ? system && isoCfg.config.system ? nixos && isoCfg.config.system.nixos ? release
    then
      isoCfg.config.system.nixos.release
    else
      "";
  isoTitleSuffix = lib.optionalString (isoRelease != "") " (${isoRelease})";
  esp = config.boot.loader.efi.efiSysMountPoint;
  # The option only exists when the Lanzaboote module is imported.
  lanzaboote = lib.attrByPath [ "boot" "lanzaboote" ] { enable = false; } config;
  isoEntryLines = [
    "title NixOS Graphical Installer${isoTitleSuffix}"
  ]
  ++ lib.optionals (isoRelease != "") [ "version ${isoRelease}" ]
  ++ [
    "linux /EFI/nixos-installer/linux"
    "initrd /EFI/nixos-installer/initrd"
    "options ${isoOptions}"
  ];
  entryText = lib.concatStringsSep "\n" isoEntryLines + "\n";
  entry = pkgs.writeText "nixos-graphical-installer.conf" entryText;
in
{
  boot.loader.systemd-boot = {
    extraEntries."nixos-graphical-installer.conf" = entryText;
    extraFiles = {
      "EFI/nixos-installer/linux" = isoKernel;
      "EFI/nixos-installer/initrd" = isoInitrd;
      "EFI/nixos-installer/${isoInstallerFileName}" = isoInstallerPath;
    };
  };

  systemd.services.nixos-installer-boot-entry = lib.mkIf lanzaboote.enable {
    description = "Install the NixOS installer rescue entry on the ESP";
    wantedBy = [ "multi-user.target" ];
    # Sign with the keys Lanzaboote generates on the first boot.
    after = [
      "local-fs.target"
      "generate-sb-keys.service"
    ];
    restartTriggers = [ entry ];
    path = [
      pkgs.coreutils
      pkgs.sbsigntool
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      dir=${esp}/EFI/nixos-installer
      install -d "$dir" ${esp}/loader/entries

      # The ISO is large: copy it only when it changed.
      if [ "$(cat "$dir/.iso-source" 2>/dev/null)" != ${isoInstallerPath} ]; then
        install -m 0644 ${isoInstallerPath} "$dir/.iso.tmp"
        mv "$dir/.iso.tmp" "$dir/${isoInstallerFileName}"
        echo ${isoInstallerPath} > "$dir/.iso-source"
      fi
      install -m 0644 ${isoInitrd} "$dir/.initrd.tmp"
      mv "$dir/.initrd.tmp" "$dir/initrd"

      if [ -r ${lanzaboote.privateKeyFile} ] && [ -r ${lanzaboote.publicKeyFile} ]; then
        sbsign --key ${lanzaboote.privateKeyFile} --cert ${lanzaboote.publicKeyFile} \
          --output "$dir/.linux.tmp" ${isoKernel}
      else
        echo "No Secure Boot keys yet: installing the installer kernel unsigned" >&2
        install -m 0644 ${isoKernel} "$dir/.linux.tmp"
      fi
      mv "$dir/.linux.tmp" "$dir/linux"

      install -m 0644 ${entry} ${esp}/loader/entries/nixos-graphical-installer.conf
    '';
  };
}
