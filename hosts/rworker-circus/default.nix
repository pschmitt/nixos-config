# A pool rworker for Circus CI (services/circus): the standard build image
# plus a circus-agent that dials the queue-runner on the Circus host over
# NetBird or Tailscale (the vpn name). The rworker autoscaler on the ad-hoc control host creates these on
# Circus demand and hands each one the pool's agent join token through the
# OpenStack user-data (`circus_join_token`), never through the image. The
# same user-data carries the private S3 cache (`nix_cache_conf`,
# `nix_cache_aws_credentials`: read-only), because a circus-agent substitutes
# through this host's Nix daemon only; without it every dependency would be
# rebuilt here.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  joinDir = "/run/circus-join";
  # Where hosts/rworker/builder.nix includes cache settings from.
  cacheDir = "/run/rworker-nix";
  # The same cache settings (substituters and keys only, no credentials) for
  # the agent: it builds through its own `nix-daemon --stdio`, which hands the
  # system daemon a substituter list from /etc/nix/nix.conf plus the Circus
  # cache, so the daemon's runtime-only S3 cache would drop out of it.
  agentNixConf = "/run/circus-agent-nix/nix.conf";
  # The queue-runner's host (services.circus.agent.runnerHost elsewhere).
  runnerHost = "rofl-15";
  agentLog = "/var/log/rworker-circus/agent.log";
  registerAgentLog = pkgs.writeShellApplication {
    name = "register-circus-agent-log";
    runtimeInputs = [
      pkgs.bash
      pkgs.coreutils
    ];
    text = ''
      export RWORKER_JOBS_DIR=${config.rworker.worker.jobsDirectory}
      export RWORKER_JOBS_SCRIPT=${inputs.rworker}/src/jobs.sh
      ${builtins.readFile ./scripts/register-agent-log.sh}
    '';
  };
  followAgentLog = pkgs.writeShellApplication {
    name = "follow-circus-agent-log";
    runtimeInputs = [ config.systemd.package ];
    text = ''
      exec journalctl --unit=circus-agent.service --boot --follow --lines=200 --no-pager \
        --output=short-iso --cursor-file="$LOGS_DIRECTORY/cursor" >> ${agentLog}
    '';
  };
in
{
  imports = [
    ../../services/circus/store-lock-reaper.nix
    ../rworker
    inputs.circus.nixosModules.circus-agent
  ];

  # Both overlays use 100.64.0.0/10. Let the NixOS firewall handle input
  # so Tailscale's source-address check does not drop NetBird replies.
  services.tailscale.extraUpFlags = [ "--netfilter-mode=off" ];

  # The metadata service hands out the user-data, including the reusable
  # join token, to anything on the VM that asks, fixed-output builds
  # included. Only root (the bootstrap units) may reach it.
  networking.firewall = {
    extraCommands = ''
      iptables -w -D OUTPUT -d 169.254.169.254 -m owner ! --uid-owner 0 -j REJECT 2>/dev/null || true
      iptables -w -A OUTPUT -d 169.254.169.254 -m owner ! --uid-owner 0 -j REJECT
    '';
    extraStopCommands = ''
      iptables -w -D OUTPUT -d 169.254.169.254 -m owner ! --uid-owner 0 -j REJECT 2>/dev/null || true
    '';
  };

  # Nothing pushes cache settings over SSH to a pool worker: circus-join
  # writes them at boot and restarts the daemon itself, before the agent.
  systemd.paths.rworker-nix-config.enable = false;

  systemd.services = {
    circus-join = {
      description = "Fetch the Circus agent join token from the user-data";
      wantedBy = [ "multi-user.target" ];
      # After it for /run/rworker/metadata.json (rworker's workerControl).
      after = [ "rworker-bootstrap.service" ];
      wants = [ "rworker-bootstrap.service" ];
      before = [ "circus-agent.service" ];
      path = [
        config.systemd.package
        pkgs.coreutils
        pkgs.curl
        pkgs.gnugrep
        pkgs.gnused
        pkgs.jq
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        StandardError = "journal+console";
      };
      script = ''
        metadata=$(sed -n 's/.*nixbot-worker\.metadata=\([^ ]*\).*/\1/p' /proc/cmdline)
        metadata="''${metadata:-http://169.254.169.254/openstack/latest}"
        install -d -m 0700 ${joinDir}
        umask 077
        user_data=$(mktemp -p ${joinDir})
        trap 'rm -f -- "$user_data"' EXIT
        curl -fsS --retry 30 --retry-delay 2 --retry-connrefused \
          "$metadata/user_data" > "$user_data"
        if ! jq -e '.circus_join_token | strings | length > 0' "$user_data" >/dev/null
        then
          echo "circus-join: no circus_join_token in the user-data" >&2
          exit 1
        fi
        jq -jr '.circus_join_token' "$user_data" > ${joinDir}/token

        # The private S3 cache, where ad-hoc workers get it from
        # `rworker nix-cache` (hosts/rworker/builder.nix): credentials first,
        # nix.conf last, then the daemon rereads its configuration before
        # the agent starts.
        if jq -e '(.nix_cache_conf | strings) and (.nix_cache_aws_credentials | strings)' "$user_data" >/dev/null
        then
          jq -jr '.nix_cache_aws_credentials + "\n"' "$user_data" > ${cacheDir}/aws-credentials
          jq -jr '.nix_cache_conf + "\n"' "$user_data" > ${cacheDir}/nix.conf
          install -D -m 0644 /dev/null ${agentNixConf}
          grep -E '^(extra-)?(substituters|trusted-public-keys) *=' ${cacheDir}/nix.conf > ${agentNixConf} || true
          systemctl restart nix-daemon.service
        else
          echo "circus-join: no private cache in the user-data, substituting from public caches only" >&2
        fi
        # The worker's OpenStack name, unique in the pool, as agent name
        # (Circus refuses a second agent under a name in use). From the
        # metadata rworker-bootstrap wrote; `hostname` is not on this
        # unit's PATH, and an empty name must fail here, not in the agent.
        name=$(jq -er '.name | strings | select(length > 0)' /run/rworker/metadata.json)
        printf 'CIRCUS_AGENT_NAME=%s\n' "$name" > ${joinDir}/env
      '';
    };

    rworker-circus-agent-log = {
      description = "Expose the Circus agent journal through rworker logs";
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        User = config.rworker.worker.user;
        Group = config.rworker.worker.user;
        SupplementaryGroups = [ "systemd-journal" ];
        LogsDirectory = "rworker-circus";
        LogsDirectoryMode = "0750";
        UMask = "0027";
        ExecStartPre = [
          "${pkgs.coreutils}/bin/touch ${agentLog}"
          # One job in the shared job directory, for every account that reads it.
          (lib.getExe registerAgentLog)
        ];
        ExecStart = lib.getExe followAgentLog;
        Restart = "on-failure";
        RestartSec = 5;
      };
    };

    circus-agent = {
      after = [ "circus-join.service" ];
      requires = [ "circus-join.service" ];
      environment.NIX_USER_CONF_FILES = agentNixConf;
      serviceConfig = {
        EnvironmentFile = "${joinDir}/env";
        ExecStart = lib.mkForce ''
          ${lib.getExe' config.services.circus-agent.package "circus-agent"} --config %t/circus-agent/circus-agent.toml --name ''${CIRCUS_AGENT_NAME}
        '';
        # The worker exists for Circus only: no slot budget to share.
        MemoryMax = lib.mkDefault "4G";
      };
    };
  };

  rworker.image = {
    # nf-md-tent
    icon = "U+F0508";
    label = "Circus agent";
    pool = "circus";
  };

  nix.settings = {
    # Leave space for concurrent build inputs and scratch on the writable store.
    min-free = 20 * 1024 * 1024 * 1024;
    max-free = 50 * 1024 * 1024 * 1024;
    # Outputs often reach the S3 cache after a first lookup missed them
    # (declaroid's APKs can only come from there): never trust a cached miss.
    narinfo-cache-negative-ttl = 0;
    # Stock Circus replaces a path's narinfo (and its NAR URL) when another
    # build uploads the same output, and the old URL then 404s. Re-check
    # cached hits after 10 minutes instead of trusting them for 30 days.
    narinfo-cache-positive-ttl = 600;
    # NixOS container tests need a UID range in the sandbox (and /dev/net).
    experimental-features = [
      "auto-allocate-uids"
      "cgroups"
    ];
    auto-allocate-uids = true;
    system-features = [ "uid-range" ];
    extra-sandbox-paths = [ "/dev/net?" ];
  };

  services.circus-agent = {
    enable = true;
    # Read by systemd (LoadCredential) when the agent starts.
    joinTokenFile = "${joinDir}/token";
    settings.agent = {
      # The runtime --name uses the worker's unique name.
      name = "rworker-circus";
      # TLS with the queue-runner host's tailnet ACME certificate, like the
      # persistent agents (services/circus/agent.nix).
      runner_url = "circus+tls://circus.${runnerHost}.${config.domains.vpn}:8443";
      # Native only: the image could run aarch64 through qemu-user, but the
      # queue-runner would then place aarch64 builds here at emulation speed.
      systems = [ "x86_64-linux" ];
      supported_features = [
        "nixos-test"
        "benchmark"
        "big-parallel"
        "uid-range"
        "circus-extras-native-kvm"
        "circus-extras-block-native-kvm"
      ];
      # The pool flavor (s1.2xlarge, 32 vCPUs). Most builds take under a
      # minute and few threads, so let eight overlap.
      max_jobs = 8;
      cores = 8;
    };
  };
}
