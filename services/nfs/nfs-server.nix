{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.nfsExports;

  expandClient =
    client:
    if lib.hasInfix "." client || lib.hasInfix ":" client then
      [ client ]
    else
      [
        "${client}.${config.domains.netbird}"
        "${client}.${config.domains.tailscale}"
      ];
  clients = lib.concatMap expandClient cfg.clients;
  rootClients = lib.concatMap expandClient cfg.rootClients;

  # "client(options)" for every client, as exports(5) wants it.
  clientList =
    options:
    lib.concatStringsSep " " (
      map (client: "${client}(${options},root_squash)") clients
      ++ map (client: "${client}(${options},no_root_squash)") rootClients
    );

  # Client names, without the plain addresses and CIDRs.
  clientNames = lib.filter (client: builtins.match "[0-9./]+|.*:.*" client == null) (
    clients ++ rootClients
  );

  refreshExports = pkgs.writeShellApplication {
    name = "nfs-exports-refresh";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.getent
      pkgs.gnugrep
      pkgs.nfs-utils
    ];
    text = builtins.readFile ../scripts/nfs-exports-refresh.sh;
  };
in
{
  config = lib.mkIf cfg.enable {
    fileSystems = builtins.listToAttrs (
      map (dir: {
        name = "${cfg.exportPath}/${dir}";
        value = {
          device = "${cfg.basePath}/${dir}";
          fsType = "none";
          options = [ "bind" ];
        };
      }) cfg.exports
    );

    services.nfs.server = {
      enable = true;

      # Keep the RPC mount daemon reachable through a host firewall. This is
      # also the port used by showmount and NFSv3 clients.
      mountdPort = 20048;
    };
    services.nfs.server.exports = ''
      ${cfg.exportPath} ${
        lib.concatMapStringsSep " " (client: "${client}(rw,fsid=0,no_subtree_check)") (
          clients ++ rootClients
        )
      }
      ${lib.concatStringsSep "\n" (
        map (dir: "${cfg.exportPath}/${dir} ${clientList cfg.exportOptions}") cfg.exports
      )}
      ${cfg.extraExports}
    '';

    # rpcbind/mountd are needed for showmount and NFSv3. NFSv4 itself only
    # needs 2049, but exposing the same fixed RPC setup as the other NFS hosts
    # keeps diagnostics and older clients working too.
    networking.firewall = lib.mkIf cfg.openFirewall {
      allowedTCPPorts = [
        111
        2049
        20048
      ];
      allowedUDPPorts = [
        111
        20048
      ];
    };

    systemd = {
      # exportfs resolves client names once, when it reads the exports, and skips
      # those it cannot resolve. Re-read them when a name was missing (no DNS at
      # boot) or has a new address (rebuilt or ephemeral peers).
      services.nfs-exports-refresh = lib.mkIf (clientNames != [ ]) {
        description = "Re-export NFS shares when client addresses change";
        after = [ "nfs-server.service" ];
        requisite = [ "nfs-server.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.escapeShellArgs ([ (lib.getExe refreshExports) ] ++ clientNames);
          RuntimeDirectory = "nfs-exports-refresh";
          RuntimeDirectoryPreserve = true;
        };
      };
      timers.nfs-exports-refresh = lib.mkIf (clientNames != [ ]) {
        description = "Check the addresses of NFS clients";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "1min";
          OnUnitInactiveSec = "1min";
        };
      };

      # On a fresh installation nfs-mountd may start before exportfs has
      # created etab. Give it an empty state file so it stays running until
      # nfs-server populates the exports.
      tmpfiles.rules = [ "f /var/lib/nfs/etab 0644 root root -" ];
    };
  };
}
