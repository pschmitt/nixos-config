{
  config,
  lib,
  ...
}:
let
  hasBtrfsFs = lib.any (fs: fs.fsType == "btrfs") (builtins.attrValues config.fileSystems);

  # noauto filesystems (disks powered on demand) are skipped: scrubbing them
  # would trigger their automount.
  scrubFileSystems = lib.unique (
    lib.mapAttrsToList (_name: fs: fs.mountPoint) (
      lib.filterAttrs (
        _name: fs: fs.fsType == "btrfs" && !lib.elem "noauto" (fs.options or [ ])
      ) config.fileSystems
    )
  );
in
{
  config = lib.mkIf hasBtrfsFs {
    services.btrfs.autoScrub = {
      enable = true;
      fileSystems = scrubFileSystems;
      limit = "100M"; # max throughput
    };
  };
}
