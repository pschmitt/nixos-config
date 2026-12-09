{
  config,
  lib,
  pkgs,
  ...
}:
let
  jbod = pkgs.writeShellApplication {
    name = "jbod";
    runtimeInputs = [
      pkgs.cryptsetup
      pkgs.gawk
      pkgs.gnugrep
      pkgs.hdparm
      pkgs.lvm2
      pkgs.mdadm
      pkgs.systemd
      pkgs.util-linux
    ];
    text = builtins.readFile ./scripts/jbod.sh;
  };
in
{
  imports = [ ./jbod-disk-config.nix ];

  options.services.jbod.remoteAuthorizedKeys = lib.mkOption {
    type = lib.types.listOf lib.types.singleLineStr;
    default = [ ];
    description = ''
      SSH public keys that may run `jbod status` or `jbod detach` as root and
      nothing else (forced command `jbod remote`), e.g. Home Assistant
      detaching the array before it cuts the enclosure's power.
    '';
  };

  config = {
    # USB JBOD (4x 8TB, mdadm RAID5 + LUKS + LVM), powered on demand: the array
    # is usually absent, which must not raise failed units or alerts.
    boot.swraid = {
      enable = true;
      mdadmConf = ''
        PROGRAM ${pkgs.coreutils}/bin/true
        ARRAY /dev/md/jbod metadata=1.2 UUID=7e54bc83:4a547d92:0890d052:754ece64
      '';
    };

    environment.systemPackages = [ jbod ];

    users.users.root.openssh.authorizedKeys.keys = map (
      key: ''restrict,command="${lib.getExe jbod} remote" ${key}''
    ) config.services.jbod.remoteAuthorizedKeys;

    # Unlocked on demand as a dependency of the /mnt/jbod/* automounts
    # (x-systemd.requires in ./jbod-disk-config.nix), never at boot. Reuses the
    # key file of the data disk, which lives on the encrypted root filesystem.
    environment.etc.crypttab.text = ''
      jbod /dev/md/jbod /etc/crypttab.d/keyfiles/data luks,noauto,nofail,x-systemd.device-timeout=60s
    '';
  };
}
