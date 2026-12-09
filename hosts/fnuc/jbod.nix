{
  pkgs,
  ...
}:
{
  # USB JBOD (4x 8TB, mdadm RAID5 + LUKS), powered on demand: the array is
  # usually absent, which must not raise failed units or alerts.
  boot.swraid = {
    enable = true;
    mdadmConf = ''
      PROGRAM ${pkgs.coreutils}/bin/true
    '';
  };
}
