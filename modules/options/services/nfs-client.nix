{ config, lib, ... }:
let
  exportPath = lib.mkOption {
    type = lib.types.path;
    default = "/export";
    description = "Remote export path on the NFS server; /export is the NFSv4 pseudoroot";
  };

  mountPoint = lib.mkOption {
    type = lib.types.path;
    default = "/mnt/data";
    description = "Local base path under which exports are mounted";
  };
in
{
  options.services.nfsMounts = {
    enable = lib.mkEnableOption "NFS export client mounts";

    server = lib.mkOption {
      type = lib.types.str;
      default = "rofl-10.${config.domains.vpn}";
      description = "Hostname of the NFS export server";
    };

    inherit exportPath mountPoint;

    exports = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "backups"
        "blobs"
        "documents"
        "mnt"
        "srv"
        "tmp"
      ];
      description = "Directory names (relative to exportPath/mountPoint) to mount";
    };

    extraServers = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            inherit exportPath mountPoint;

            exports = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              description = "Directory names (relative to exportPath/mountPoint) to mount";
            };
          };
        }
      );
      default = { };
      example = lib.literalExpression ''
        {
          "media.example.org".exports = [ "videos" ];
        }
      '';
      description = "Further NFS servers to mount from, by hostname";
    };
  };
}
