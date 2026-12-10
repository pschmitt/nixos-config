{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.nixpp.adbReverseTunnel;
in
{
  options.nixpp.adbReverseTunnel = {
    enable = lib.mkEnableOption ''
      a guest service that keeps a reverse SSH tunnel open to another host,
      exposing the device's adbd TCP port on that host's loopback. A fallback
      ADB route for when USB and direct Wi-Fi ADB are not available; the
      remote end (see `services.adb-proxy.devices.<name>.reverseTunnel`)
      only accepts this one forwarding'';

    host = lib.mkOption {
      type = lib.types.str;
      example = "adb-host.lan";
      description = ''
        Host or ssh alias (`~/.ssh/config`) to tunnel to. Its host key,
        under the name ssh checks it by (`HostKeyAlias`), must be in the
        guest's known hosts (`/etc/ssh/ssh_known_hosts`, from the private
        host keys); the connection never accepts unknown keys.
      '';
    };

    user = lib.mkOption {
      type = lib.types.str;
      example = "adb-tunnel-device";
      description = "Restricted account on `host` that is only allowed this forwarding.";
    };

    sshPort = lib.mkOption {
      type = lib.types.port;
      default = 22;
      description = "SSH port of `host`.";
    };

    remotePort = lib.mkOption {
      type = lib.types.port;
      example = 15566;
      description = "Loopback port on `host` that reaches adbd.";
    };

    localPort = lib.mkOption {
      type = lib.types.port;
      default = 5555;
      description = "adbd's TCP port on this device (see `nixpp.adbTcpPort`).";
    };

    identityFile = lib.mkOption {
      type = lib.types.str;
      default = "${config.user.home}/.ssh/id_ed25519";
      defaultText = lib.literalExpression ''"''${config.user.home}/.ssh/id_ed25519"'';
      description = "Private key of the guest user; its public half is authorized on `host`.";
    };
  };

  config = lib.mkIf cfg.enable {
    # runit restarts the process whenever it exits, so a dropped tunnel
    # (Wi-Fi change, sleeping device) comes back by itself. The client
    # settings of ~/.ssh/config that multiplex connections must not apply:
    # a shared master would carry the forwarding instead of this process.
    services.adb-reverse-tunnel.command = [
      "${pkgs.openssh}/bin/ssh"
      "-N"
      "-T"
      "-o"
      "BatchMode=yes"
      "-o"
      "ExitOnForwardFailure=yes"
      "-o"
      "ServerAliveInterval=30"
      "-o"
      "ServerAliveCountMax=3"
      "-o"
      "ConnectTimeout=20"
      "-o"
      "ControlMaster=no"
      "-o"
      "ControlPath=none"
      "-o"
      "StrictHostKeyChecking=yes"
      "-o"
      "GlobalKnownHostsFile=/etc/ssh/ssh_known_hosts"
      "-o"
      "IdentitiesOnly=yes"
      "-i"
      cfg.identityFile
      "-p"
      (toString cfg.sshPort)
      "-R"
      "127.0.0.1:${toString cfg.remotePort}:127.0.0.1:${toString cfg.localPort}"
      "${cfg.user}@${cfg.host}"
    ];
  };
}
