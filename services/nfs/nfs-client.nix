{ config, lib, ... }:
let
  cfg = config.services.nfsMounts;

  mkMounts =
    server:
    {
      exportPath,
      mountPoint,
      exports,
    }:
    builtins.listToAttrs (
      map (dir: {
        name = "${mountPoint}/${dir}";
        value = {
          device = "${server}:${
            if toString exportPath == "/export" then "/${dir}" else "${exportPath}/${dir}"
          }";
          fsType = "nfs";
          options = [
            "noauto"
            "x-systemd.automount"
            "x-systemd.idle-timeout=600"
            "vers=4"
            "soft"
            "timeo=50"
            "retrans=3"
          ];
        };
      }) exports
    );
in
{
  config = lib.mkIf cfg.enable {
    fileSystems = lib.mkMerge (
      [ (mkMounts cfg.server { inherit (cfg) exportPath mountPoint exports; }) ]
      ++ lib.mapAttrsToList mkMounts cfg.extraServers
    );
  };
}
