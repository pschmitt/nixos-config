# `ktunnel expose` instances: services.ktunnel.tunnels.<unit name> runs one
# tunnel as systemd unit <unit name>. Shared by every ktunnel exposure module so
# all consumers get the same, battle-tested behavior instead of drifting apart.
#
# A tunnel can die without its process exiting, so Restart=on-failure does not
# catch it. Pair every tunnel with an end-to-end Monit check that restarts it.
#
# Deliberately does NOT pass `--reuse` to `ktunnel expose`: reattaching to an
# existing server pod can hit a ktunnel bug where a stale leftover session
# kills the client's local tunnel listener without crashing the process (the
# unit stays "active (running)" while every connection through the tunnel is
# silently refused). Always provisioning a fresh Service/Deployment on start
# avoids that failure mode entirely.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    mapAttrsToList
    mkIf
    mkMerge
    mkOption
    types
    ;

  cfg = config.services.ktunnel;

  tunnelModule = {
    options = {
      description = mkOption {
        type = types.str;
        description = "Description of the tunnel's systemd unit.";
      };

      serviceName = mkOption {
        type = types.str;
        description = "Kubernetes Service name (`ktunnel expose <serviceName> ...`).";
      };

      namespace = mkOption {
        type = types.str;
        description = "Kubernetes namespace of the exposed Service.";
      };

      localPort = mkOption {
        type = types.port;
        description = "Local port the tunnel forwards to.";
      };

      kubeconfig = mkOption {
        type = types.str;
        description = "Path to the kubeconfig used for the cluster.";
      };

      tunnelPort = mkOption {
        type = types.port;
        description = "ktunnel's own port (`ktunnel -p`).";
      };

      image = mkOption {
        type = types.str;
        description = "ktunnel server image deployed into the cluster.";
      };

      user = mkOption {
        type = types.str;
        default = "ktunnel";
        description = "User the tunnel runs as.";
      };

      group = mkOption {
        type = types.str;
        default = "ktunnel";
        description = "Group the tunnel runs as.";
      };

      afterUnits = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "tinyproxy.service" ];
        description = "Units the tunnel starts after, e.g. the local service it forwards to.";
      };
    };
  };

  kubectl = "${pkgs.kubectl}/bin/kubectl";

  tunnelServices = unit: t: {
    ${unit} = {
      inherit (t) description;
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ] ++ t.afterUnits;
      environment = {
        HOME = "/var/lib/ktunnel";
        KUBECONFIG = t.kubeconfig;
      };
      serviceConfig = {
        User = t.user;
        Group = t.group;
        ExecStartPre = [
          "-${kubectl} --kubeconfig ${t.kubeconfig} create namespace ${t.namespace}"
          # `ktunnel expose` always provisions a fresh Deployment/Service
          # (see the --reuse note above) and fails outright if one is
          # already there. A prior instance normally deletes its own on a
          # graceful stop, but an ungraceful exit (OOM, SIGKILL after
          # StopTimeout, host reboot) can leave one behind, which then
          # wedges every future start in a permanent AlreadyExists crash
          # loop -- Restart=on-failure and Monit's restart just
          # repeat the same failure forever. Deleting first makes startup
          # idempotent regardless of how the previous instance died.
          "-${kubectl} --kubeconfig ${t.kubeconfig} delete deployment,service ${t.serviceName} --namespace ${t.namespace} --ignore-not-found --wait --timeout=30s"
        ];
        ExecStart = "${pkgs.ktunnel}/bin/ktunnel -p ${toString t.tunnelPort} expose ${t.serviceName} ${toString t.localPort} --namespace ${t.namespace} --server-image ${t.image}";
        Restart = "on-failure";
        RestartSec = "30s";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        ReadWritePaths = [ "/var/lib/ktunnel" ];
        CapabilityBoundingSet = "";
        AmbientCapabilities = "";
      };
      wantedBy = [ "multi-user.target" ];
    };
  };
in
{
  options.services.ktunnel.tunnels = mkOption {
    type = types.attrsOf (types.submodule tunnelModule);
    default = { };
    description = "`ktunnel expose` instances, keyed by systemd unit name.";
  };

  config = mkIf (cfg.tunnels != { }) {
    users.groups.ktunnel = { };
    users.users.ktunnel = {
      group = "ktunnel";
      isSystemUser = true;
      description = "ktunnel k8s tunnel service account";
    };

    systemd = {
      tmpfiles.rules = [
        "d /var/lib/ktunnel 0700 ktunnel ktunnel - -"
      ];
      services = mkMerge (mapAttrsToList tunnelServices cfg.tunnels);
    };
  };
}
