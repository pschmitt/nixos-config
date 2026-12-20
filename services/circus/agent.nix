# A persistent circus-agent (build agent for Circus CI, ./default.nix). It
# builds through this host's Nix daemon, next to nixbot's builds on the shared
# build nodes, so it takes few slots and the queue-runner skips it under
# pressure (psi_threshold).
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.circus.agent;
  extras = inputs.circus-extras.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  imports = [ inputs.circus.nixosModules.circus-agent ];

  options.services.circus.agent = {
    runnerHost = lib.mkOption {
      type = lib.types.str;
      example = "rofl-15";
      description = "Host running the Circus queue-runner, reached over NetBird or Tailscale.";
    };

    maxJobs = lib.mkOption {
      type = lib.types.ints.positive;
      default = 4;
      description = "Concurrent Circus builds on this host.";
    };

    cores = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 4;
      description = "Nix `cores` per Circus build (0: the host default).";
    };
  };

  config = {
    # Same value as on the other agents; the queue-runner holds its hash.
    sops.secrets."circus/agent-join-token" = config.sops.mkHostSecret { };

    # Outputs often reach the S3 cache after a first lookup missed them
    # (declaroid's APKs can only come from there): never trust a cached miss.
    nix.settings.narinfo-cache-negative-ttl = 0;
    # Stock Circus replaces a path's narinfo (and its NAR URL) when another
    # build uploads the same output, and the old URL then 404s. Re-check
    # cached hits after 10 minutes instead of trusting them for 30 days.
    nix.settings.narinfo-cache-positive-ttl = 600;

    services.circus-agent = {
      enable = true;
      joinTokenFile = config.sops.secrets."circus/agent-join-token".path;
      settings.agent = {
        name = config.networking.hostName;
        # TLS with the queue-runner host's tailnet ACME certificate.
        runner_url = "circus+tls://circus.${cfg.runnerHost}.${config.domains.vpn}:8443";
        systems = [ "x86_64-linux" ];
        supported_features = [
          "nixos-test"
          "benchmark"
          "big-parallel"
          "circus-extras-native-kvm"
          "circus-extras-block-native-kvm"
        ];
        max_jobs = cfg.maxJobs;
        inherit (cfg) cores;
      };
    };

    systemd = {
      # The agent process only: builds run in the Nix daemon's cgroup.
      services.circus-agent.serviceConfig.MemoryMax = "2G";

      # circus-agent can abandon a `nix-daemon --stdio` session half-way through a
      # transfer; the daemon worker then holds a store path lock forever and every
      # other Nix process needing that path hangs silently (nixos-upgrade on
      # rofl-15, 2026-12-02). End such sessions once they have made no progress
      # for 15 minutes.
      services.circus-store-lock-reaper = {
        description = "End stalled circus-agent Nix sessions that hold store locks";
        serviceConfig = {
          Type = "oneshot";
          StateDirectory = "circus-store-lock-reaper";
          TimeoutStartSec = "1min";
          ExecStart = lib.escapeShellArgs [
            (lib.getExe' extras "circus-store-lock-reaper")
            "--user"
            "circus-agent"
            "--stale-minutes"
            "15"
            "--state-file"
            "/var/lib/circus-store-lock-reaper/state.json"
          ];
        };
      };
      timers.circus-store-lock-reaper = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "5min";
          OnUnitInactiveSec = "2min";
        };
      };
    };
  };
}
