{ lib, ... }:
{
  options.services.nfsExports = {
    enable = lib.mkEnableOption "NFS export server";

    clients = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [
        "build-host"
        "192.0.2.0/24"
      ];
      description = ''
        Who may mount the exports, with root squashed. A bare host name stands
        for that host on both mesh networks (NetBird and Tailscale); names
        with a dot, addresses and CIDRs are taken as they are.
      '';
    };

    rootClients = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Like {option}`services.nfsExports.clients`, but root on these hosts
        stays root on the exports (no_root_squash). That amounts to root on the
        server, so list only hosts that already have it.
      '';
    };

    openFirewall = lib.mkEnableOption "the NFS ports on every interface (mesh interfaces are always trusted)";

    basePath = lib.mkOption {
      type = lib.types.path;
      default = "/mnt/data";
      description = "Base path containing the directories to export, bind-mounted under exportPath";
    };

    exportPath = lib.mkOption {
      type = lib.types.path;
      default = "/export";
      description = "Path under which exports are bind-mounted and served";
    };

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
      description = "Directory names (relative to basePath/exportPath) to export via NFS";
    };

    exportOptions = lib.mkOption {
      type = lib.types.str;
      default = "rw,nohide,insecure,no_subtree_check";
      description = "Export options applied to each exported directory; root squashing follows from the client lists";
    };

    extraExports = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Extra raw export lines to append to services.nfs.server.exports";
    };
  };
}
