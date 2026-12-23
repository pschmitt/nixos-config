# Brings the emulator's adbd to an adbhub through a reverse SSH tunnel
# (services.adbhub.devices.<name>.reverseTunnel on the hub).
#
# Not an adbhub cluster node on purpose: the cluster's pre-shared key gives
# access to every device on the hub, and this host runs arbitrary apps.
# The tunnel user may only open its one loopback port.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.android-emulator.adbTunnel;
  inherit (cfg) hub;
  hubKeys =
    (lib.importJSON (inputs.nixos-config-private.outPath + "/data/ssh-hosts.generated.json")).${hub};
  knownHosts = pkgs.writeText "adb-tunnel-known-hosts" ''
    ${hub} ${hubKeys.ed25519}
    ${hub} ${hubKeys.mldsa44-ed25519}
  '';

  tunnel = pkgs.writeShellApplication {
    name = "adb-tunnel";
    runtimeInputs = [ config.programs.ssh.package ];
    runtimeEnv = {
      HUB_ALIAS = hub;
      HUB_ROUTES = "${hub}.${config.domains.netbird} ${hub}.${config.domains.tailscale}";
      KNOWN_HOSTS = knownHosts;
      REMOTE_PORT = toString cfg.port;
      TUNNEL_USER = cfg.user;
    };
    text = builtins.readFile ./scripts/adb-tunnel.sh;
  };
in
{
  options.services.android-emulator.adbTunnel = {
    enable = lib.mkEnableOption "the reverse SSH tunnel to the adbhub";
    hub = lib.mkOption {
      type = lib.types.str;
      description = "Host that runs the adbhub.";
    };
    port = lib.mkOption {
      type = lib.types.port;
      description = "Loopback port on the hub, its `reverseTunnel.port` for this device.";
    };
    user = lib.mkOption {
      type = lib.types.str;
      default = "adb-tunnel-${config.networking.hostName}";
      defaultText = lib.literalMD "`adb-tunnel-` and the host name";
      description = "The hub's tunnel user for this device.";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.adb-tunnel = {
      description = "Reverse SSH tunnel from the emulator's adbd to adbhub";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      startLimitIntervalSec = 0;
      serviceConfig = {
        ExecStart = lib.getExe tunnel;
        Restart = "always";
        RestartSec = 10;
        DynamicUser = true;
        # The host key is the client identity: no further secret to keep.
        LoadCredential = "identity:/etc/ssh/ssh_host_ed25519_key";
        ProtectHome = true;
      };
    };
  };
}
