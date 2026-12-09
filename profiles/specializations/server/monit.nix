{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
# Inspired by https://github.com/dschrempf/blog/blob/7d88061796fb790f0d5b984b62629a68e6882c99/hugo/content/Linux/2024-02-14-Monitoring-a-home-server.md
let
  needsReboot = pkgs.writeShellScript "needs-reboot" ''
    OUTPUT=$(${
      inputs.nixos-needsreboot.packages.${pkgs.stdenv.hostPlatform.system}.default
    }/bin/nixos-needsreboot 2>&1 | ${pkgs.strip-ansi}/bin/strip-ansi)
    echo "$OUTPUT"
    ${pkgs.gnugrep}/bin/grep -q 'Reboot not required' <<< "$OUTPUT"
  '';

  failedTimers = pkgs.writeShellApplication {
    name = "failed-systemd-timers";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.systemd
    ];
    text = builtins.readFile ./scripts/failed-systemd-timers.sh;
  };

  failedServices = pkgs.writeShellApplication {
    name = "failed-systemd-services";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.systemd
    ];
    text = builtins.readFile ./scripts/failed-systemd-services.sh;
  };

  filesystemAvailable = pkgs.writeShellApplication {
    name = "filesystem-available";
    runtimeInputs = [ pkgs.coreutils ];
    text = builtins.readFile ./scripts/filesystem-available.sh;
  };

  monitGeneral = ''
    set daemon 60
    include /etc/monit/conf.d/*

    # https://mmonit.com/monit/documentation/monit.html#LIMITS
    set limits {
      # check program's output truncate limit, default: 512 B
      programOutput:     1 MB,

      # limit for send/expect protocol test, default: 256 B
      sendExpectBuffer:  1 MB,

      # limit for file content test, default: 512 B
      fileContentBuffer: 1 MB,

      # limit for HTTP content test, default: 1 MB
      httpContentBuffer: 2 MB,

      # timeout for network I/O, default: 5 s
      networkTimeout:    20 s,

      # timeout for check program, default: 300 s
      programTimeout:    300 s,

      # timeout for service stop, default: 30 s
      stopTimeout:       120 s,

      # timeout for service start, default: 30 s
      startTimeout:      300 s,

      # timeout for service restart, default: 30 s
      restartTimeout:    600 s
    }
  '';

  # Below will exclude NFS, bind and noauto mounts (the latter are expected
  # to be absent, e.g. disks that are powered on demand)
  nonNFSFileSystems = lib.filterAttrs (
    _name: fs:
    fs.fsType != "nfs" && !lib.elem "bind" (fs.options or [ ]) && !lib.elem "noauto" (fs.options or [ ])
  ) config.fileSystems;
  # Btrfs subvolumes share capacity. Keep the first mountpoint (normally /)
  # for each backing device so both capacity checks report it only once.
  # Other filesystem types retain their individual mount checks.
  monitoredFileSystems = lib.foldl' (
    selected: fs:
    if
      fs.fsType == "btrfs"
      && lib.any (other: other.fsType == "btrfs" && other.device == fs.device) selected
    then
      selected
    else
      selected ++ [ fs ]
  ) [ ] (builtins.attrValues nonNFSFileSystems);
  mountPoints = map (fs: fs.mountPoint) monitoredFileSystems;

  filesystemChecks = lib.concatMap (mountpoint: [
    {
      name = "filesystem ${mountpoint}";
      value = {
        type = "filesystem";
        path = mountpoint;
        group = "storage";
        conditions = "if space usage > 85% then alert";
      };
    }
    # Btrfs can report substantial free blocks that are unavailable for
    # writes because they belong to allocated metadata chunks. Monit's
    # native usage check uses total free blocks; also check the
    # available-to-writers value.
    {
      name = "filesystem available ${mountpoint}";
      value = {
        type = "program";
        path = "${lib.getExe filesystemAvailable} ${lib.escapeShellArg mountpoint}";
        group = "storage";
        conditions = "if status != 0 then alert";
      };
    }
  ]) mountPoints;

  renderMonitConfig = pkgs.writeShellScript "render-monit-config" ''
    MONIT_CONF_DIR=/etc/monit/conf.d
    mkdir -p "$MONIT_CONF_DIR"

    MAIN_NIC=$(${pkgs.iproute2}/bin/ip --json route | \
      ${pkgs.jq}/bin/jq -r '
        [[.[] | select(.dst == "default")] | sort_by(.metric)[] | .dev][0]
      ')

    if [[ -z "$MAIN_NIC" || "$MAIN_NIC" == "null" ]]
    then
      echo "WARNING: failed to determine main network interface. Trying to find the first physical nic." >&2
      MAIN_NIC=$(${pkgs.iproute2}/bin/ip -j link show | \
        ${pkgs.jq}/bin/jq -er '
          [.[] | select(.link_type == "ether" and (.ifname | test("docker") | not))][0].ifname
        ')
    fi

    if [[ -z "$MAIN_NIC" || "$MAIN_NIC" == "null" ]]
    then
      echo "ERROR: failed to determine main network interface" >&2
      exit 0
    fi

    cat > "$MONIT_CONF_DIR/network" <<EOF
    check network main-nic with interface $MAIN_NIC
      group "network"
      if link down then alert
    EOF
  '';
in
{
  sops = {
    secrets = {
      "monit/config/httpd" = { };
      "monit/config/mmonit" = { };
      "monarch/collector/password" = { };
    };

    templates.monitSecretConfig = {
      content = builtins.concatStringsSep "\n" [
        # only include the mmonit config if this is not a cattle server
        (lib.optionalString (!config.hardware.cattle) config.sops.placeholder."monit/config/mmonit")
        # Monarch has no license to protect, so cattle servers report to it too
        "set mmonit https://monit:${
          config.sops.placeholder."monarch/collector/password"
        }@monarch.${config.domains.main}/collector"
        config.sops.placeholder."monit/config/httpd"
      ];

      mode = "0400";
      owner = "root";
      group = "root";
      # monit does not pick up conf.d changes on its own
      reloadUnits = [ "monit.service" ];
    };
  };

  environment.etc = {
    "monit/conf.d/secret-config".source = config.sops.templates.monitSecretConfig.path;
  };

  services.monit = {
    # monit runs on every server; cattle servers merely skip the M/Monit
    # registration (see the sops template above) to stay off the license.
    enable = true;
    checks = builtins.listToAttrs filesystemChecks // {
      system = {
        type = "system";
        name = config.networking.hostName;
        conditions = ''
          if loadavg (15min) per core > 1 for 5 times within 15 cycles then alert
          if memory usage > 80% for 4 cycles then alert
          if uptime < 1 hours then alert
        '';
      };
      "Reboot required" = {
        type = "program";
        path = "${needsReboot}";
        group = "system";
        every = 2;
        conditions = "if status > 0 then alert";
      };
      "systemd timers" = {
        type = "program";
        path = lib.getExe failedTimers;
        group = "system";
        conditions = "if status > 0 then alert";
      };
      "systemd services" = {
        type = "program";
        path = lib.getExe failedServices;
        group = "system";
        conditions = "if status > 0 then alert";
      };
    };
    # NOTE The restic check lives in restic.nix so that hosts without
    # restic backups (cattle) do not get a permanently failing check.
    # Daemon settings only; checks are declared above.
    config = monitGeneral;
  };

  systemd.services.monit.preStart = "${renderMonitConfig}";
}
