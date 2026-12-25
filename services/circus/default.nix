# Circus CI (github:manic-systems/circus): server, evaluator, queue-runner and
# PostgreSQL on one host, which must share one Nix store (see README.md). The
# queue-runner never builds here: all builds go to circus-agent instances
# (./agent.nix). Statuses, PR webhooks, S3 upload and GitHub Actions agents are
# opt-in.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.circus;
  inherit (config.networking) hostName;

  # Public dashboard behind the SSO gate, and the tailnet-only vhost (and its
  # certificate). Agents get the vpn name of it, whose record points at
  # whichever of NetBird and Tailscale works.
  publicHost = "circus.${config.domains.main}";
  buildHost = "build.${config.domains.main}";
  tailnetHost = "circus.${hostName}.${config.domains.netbird}";
  agentHost = "circus.${hostName}.${config.domains.vpn}";

  serverPort = 3000;
  rpcPort = 8443;
  tailnetCertDir = config.security.acme.certs.${tailnetHost}.directory;
  secret = name: config.sops.secrets."circus/${name}".path;
  placeholder = name: config.sops.placeholder."circus/${name}";

  # Nix 2.34's FdSource::hasData select()s on the daemon connection, so glibc
  # aborts the evaluator ("bit out of range 0 - FD_SETSIZE") once it holds more
  # than 1023 fds, stranding the running evaluation. It gets there within a
  # day: it keeps its daemon connections and every git pack it ever read open.
  # The patch is the poll() version of Nix 2.35; drop it once Circus builds
  # against Nix 2.35 or later.
  evaluatorPackage =
    (inputs.circus.lib.mkPackages (
      inputs.nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system}.extend (
        _final: prev: {
          nixVersions = prev.nixVersions // {
            nix_2_34 = prev.nixVersions.nix_2_34.appendPatches [ ./nix-fdsource-poll.patch ];
          };
        }
      )
    )).circus-evaluator;

  # Nix adds a git pack to its tarball cache for every fetch and never
  # repacks it. --geometric only rolls up small packs (cheap, and a no-op when
  # there is nothing to do) and keeps every object of the packs it merges:
  # the cache has no refs, so a reachability-based repack would empty it.
  evaluatorGitCache = "/var/lib/circus-evaluator/.cache/nix/tarball-cache-v2";
  repackEvaluatorGitCache = pkgs.writeShellScript "circus-evaluator-git-cache-repack" ''
    set -eu
    if [ -d ${evaluatorGitCache}/objects/pack ]; then
      exec ${lib.getExe pkgs.git} -C ${evaluatorGitCache} repack -d --geometric=2 -q
    fi
  '';

  # A crash during a fetch leaves an empty lock next to the ref it was writing,
  # and every later evaluation of that repository fails on it. Nothing else
  # writes refs there, so before the evaluator starts they are all stale.
  removeStaleRefLocks = pkgs.writeShellScript "circus-evaluator-remove-stale-ref-locks" ''
    exec ${lib.getExe pkgs.findutils} /var/lib/circus-evaluator \
      -path '*/refs/*' -name '*.lock' -type f -empty -print -delete
  '';

in
{
  imports = [
    inputs.circus.nixosModules.circus
    inputs.circus-extras.nixosModules.default
    ./agent.nix
    ./artifact-bridge
    ./cache-sync.nix
    ./consumer-builds
    ./effects
    ./worker-policy.nix
    ./s3-cache.nix
    (import ./github.nix { inherit publicHost; })
    (import ./nginx.nix { inherit publicHost buildHost tailnetHost; })
  ];

  options.services.circus = {
    priorityNudger.enable = lib.mkEnableOption "steering ready jobs toward idle x86 builders";
    projectOwner = lib.mkOption {
      type = lib.types.strMatching "[A-Za-z0-9-]+";
      description = "Default GitHub owner for project entries without an explicit repository.";
    };
    hostOutputs = {
      project = lib.mkOption {
        type = lib.types.nullOr (lib.types.strMatching "[a-z0-9_-]+");
        default = null;
        description = "Project enabled for exact-commit host output lookups on the tailnet.";
      };
    };
    projects = lib.mkOption {
      default = { };
      description = "Circus projects and their integration settings, keyed by Circus project name.";
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, ... }: {
            options = {
              repository = lib.mkOption {
                type = lib.types.strMatching "[A-Za-z0-9-]+/[A-Za-z0-9_.-]+";
                default = "${cfg.projectOwner}/${name}";
                description = "GitHub repository as owner/name.";
              };
              privateGit = lib.mkEnableOption "scoped GitHub App authentication for this repository";
              jobsets = lib.mkOption {
                description = "Upstream Circus jobsets keyed by jobset name.";
                type = lib.types.attrsOf (
                  lib.types.submodule {
                    options = {
                      expression = lib.mkOption {
                        type = lib.types.str;
                        description = "Nix flake output evaluated by Circus.";
                      };
                      branch = lib.mkOption {
                        type = lib.types.str;
                        default = "main";
                        description = "Git branch evaluated by this jobset.";
                      };
                      systems = lib.mkOption {
                        type = lib.types.nullOr (lib.types.listOf lib.types.str);
                        default = null;
                        description = "Systems evaluated by this jobset. Null uses the upstream default.";
                      };
                      onlyBuildLatest = lib.mkOption {
                        type = lib.types.bool;
                        default = true;
                        description = ''
                          Cancel an older push's evaluation and builds when a newer one arrives.
                          Interval jobsets need false.
                        '';
                      };
                      triggerMode = lib.mkOption {
                        type = lib.types.nullOr (
                          lib.types.enum [
                            "source_change"
                            "interval"
                          ]
                        );
                        default = null;
                        description = ''
                          `source_change` evaluates new pushes (the upstream default); `interval`
                          evaluates the branch head every checkInterval seconds, ignoring pushes,
                          and builds with `--rebuild` as a reproducibility check, so its outputs
                          must already be valid on the builder (never true on ephemeral agents).
                        '';
                      };
                      checkInterval = lib.mkOption {
                        type = lib.types.nullOr lib.types.ints.positive;
                        default = null;
                        description = "Seconds between source polls, or between interval evaluations.";
                      };
                    };
                  }
                );
              };
              workers = {
                nativeArm = lib.mkEnableOption "native ARM GitHub workers";
                qemuArm = lib.mkEnableOption "ARM QEMU overflow workers";
                armPullRequests = lib.mkEnableOption "trusted pull requests on native ARM";
                nativeKvm = lib.mkEnableOption "native KVM GitHub workers";
                kvmPullRequests = lib.mkEnableOption "trusted pull requests on native KVM";
              };
              consumerBuild.enable = lib.mkEnableOption "native ARM builds against consumer flake pins";
              artifactBridge = {
                enable = lib.mkEnableOption "publishing this project's Circus outputs to Niks3";
                jobsets = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  default = [ "x86_64" ];
                  description = "Jobsets whose package outputs the bridge publishes.";
                };
                publishPullRequests = lib.mkEnableOption "publishing artifacts for trusted pull requests";
                pullRequestChecks = lib.mkOption {
                  type = lib.types.enum [
                    "none"
                    "build-and-e2e"
                    "e2e"
                  ];
                  default = "none";
                  description = "Downstream GitHub checks to dispatch after publishing PR artifacts.";
                };
              };
            };
          }
        )
      );
    };
    rworkerPool.enable = lib.mkEnableOption ''
      ephemeral pool agents on rworkers (the rworker autoscaler on the ad-hoc
      control host, profile circus): a second agent join token
      (circus/pool-join-token-sha256) and a read-only API key
      (circus/autoscaler-api-key) for its demand checks, which read the
      operator queue on the tailnet-only vhost
    '';

    qemuOverflow.enable = lib.mkEnableOption ''
      the ARM QEMU overflow fallback (rworker VMs) after the QEMU image is available
      in the worker pool
    '';

    allowLocalBuilds = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Allow the queue-runner to build on this host. Off: every build goes to
        an agent, enforced by an assertion.
      '';
    };

    githubActionsAgents = {
      enable = lib.mkEnableOption ''
        ephemeral aarch64 circus-agents on GitHub Actions arm runners
        (.github/workflows/circus-native-stock.yml), joining over NetBird
      '';
      kvm.enable = lib.mkEnableOption "ephemeral x86_64 GitHub Actions agents for KVM jobs";
      pullRequestAuthorIdsFile = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Runtime JSON array of GitHub account IDs whose verified PRs may use the separate ARM worker pool.";
      };

    };
  };

  config = {
    # GC walks the closure of every live root. With derivers it also keeps and
    # walks their whole build graphs (four times as many .drv files as other
    # paths here), which took most of an hour. Circus roots the derivations of
    # pending builds itself.
    nix.settings.keep-derivations = false;

    assertions = [
      {
        # Circus refuses this combination at startup, which would stop the server.
        assertion = lib.all (job: job.triggerMode != "interval" || !job.onlyBuildLatest) (
          lib.concatMap (project: lib.attrValues project.jobsets) (lib.attrValues cfg.projects)
        );
        message = "Circus interval jobsets need onlyBuildLatest = false.";
      }
      {
        assertion = !cfg.priorityNudger.enable || cfg.rworkerPool.enable;
        message = "Circus priority steering requires the rworker inventory adapter.";
      }
      {
        assertion = !cfg.githubWebhook.enable || cfg.rworkerPool.enable;
        message = "The GitHub App router requires the read-only rworker API key.";
      }
      {
        assertion =
          cfg.allowLocalBuilds
          || (cfg.settings.queue_runner.workers == 0 && cfg.settings.queue_runner.local_systems == [ ]);
        message = "services.circus: the queue-runner must not build locally (workers = 0, local_systems = []).";
      }
      {
        assertion = !cfg.githubActionsAgents.enable || (cfg.githubApp.enable && cfg.rworkerPool.enable);
        message = "The native GitHub workers require the GitHub App and the Extras autoscaler.";
      }
      {
        assertion = !cfg.githubActionsAgents.kvm.enable || cfg.githubActionsAgents.enable;
        message = "services.circus.githubActionsAgents.kvm requires githubActionsAgents.enable.";
      }
      {
        assertion = !cfg.qemuOverflow.enable || cfg.githubActionsAgents.enable;
        message = "QEMU overflow requires the native worker admission service.";
      }
      {
        assertion = cfg.githubActionsAgents.pullRequestAuthorIdsFile == null || cfg.s3Upload.enable;
        message = "Circus GitHub PR workers require presigned S3 uploads.";
      }
    ];

    sops = {
      secrets = {
        # API key of the declarative admin (dashboard login and circusctl).
        "circus/admin-api-key" = config.sops.mkHostSecret { };
        # Nix cache signing key (`nix key generate-secret`); public half below.
        "circus/cache-signing-key" = config.sops.mkHostSecret { };
        "circus/webhook-encryption-key" = config.sops.mkHostSecret { };
        # SHA-256 of circus/agent-join-token (./agent.nix).
        "circus/agent-join-token-sha256" = config.sops.mkHostSecret { };
      }
      // lib.optionalAttrs cfg.rworkerPool.enable {
        # SHA-256 of the pool's join token (held by the autoscaler, handed to
        # each pool worker in its user-data) and the autoscaler's API key.
        "circus/pool-join-token-sha256" = config.sops.mkHostSecret { };
        "circus/autoscaler-api-key" = config.sops.mkHostSecret { };
      }
      // lib.optionalAttrs cfg.priorityNudger.enable {
        "circus/priority-api-key" = config.sops.mkHostSecret { };
      }
      // lib.optionalAttrs cfg.githubActionsAgents.enable {
        "circus/native-agent-join-token" = config.sops.mkHostSecret { };
        "circus/native-agent-join-token-sha256" = config.sops.mkHostSecret { };
      };

      # Values without a *_file setting reach Circus as CIRCUS_A__B
      # environment overrides, so they never land in the Nix store. Only the
      # queue-runner reads [queue_runner]: the server would reject a partial
      # rpc table.
      templates = {
        "circus-queue-runner.env".content =
          let
            joinTokens = ''
              CIRCUS_QUEUE_RUNNER__RPC__JOIN_TOKENS="[{ name = 'rofl', token_hash = '${placeholder "agent-join-token-sha256"}' }${lib.optionalString cfg.rworkerPool.enable ", { name = 'rworker-pool', token_hash = '${placeholder "pool-join-token-sha256"}' }"}${lib.optionalString cfg.githubActionsAgents.enable ", { name = 'github-native', token_hash = '${placeholder "native-agent-join-token-sha256"}' }"}]"
            '';
          in
          if cfg.s3Upload.enable then lib.removeSuffix "\n" joinTokens else joinTokens;
      };
    };

    services = {
      circus = {
        enable = true;
        server.enable = true;
        evaluator.enable = true;
        inherit evaluatorPackage;
        queueRunner.enable = true;
        # Native PostgreSQL on this host, peer authentication (upstream module).
        database.createLocally = true;
        settings = {
          server = {
            host = "127.0.0.1";
            port = serverPort;
            max_body_size = 16 * 1024 * 1024;
            # nginx terminates TLS (publicHost).
            force_secure_cookies = true;
            allowed_origins = [
              "https://${publicHost}"
              "https://${buildHost}"
            ];
            webhook_secret_encryption_key_file = secret "webhook-encryption-key";
          };

          ui = {
            brand_subtitle = "";
            favicon_url = "/favicon.ico";
            custom_css = toString (
              pkgs.writeText "circus-sidebar.css" ''
                @media (min-width: 761px) {
                  .app-shell {
                    grid-template-columns: 168px minmax(0, 1fr);
                  }
                  .app-shell > .sidebar {
                    width: auto;
                    min-width: 0;
                  }
                }
              ''
            );
          };

          evaluator = {
            # Pure, restricted evaluation like nixbot's. With an impure one, the
            # lazyvim-nix module stats ~/.config at eval time (README.md).
            restrict_eval = true;
            allow_ifd = true;
            auto_allowed_uris = true;
            # Circus derives gitlab:kubernetes%2Fcode/… from the lock, but Nix asks for the
            # subgroup input percent-encoded once more (%252F); without this the work
            # inputs of nixos-config-private are refused and the laptops do not evaluate.
            allowed_uris = [ "gitlab:kubernetes%252Fcode/" ];
            require_locked_flake = true;
            # Two at once: a small repository no longer waits behind a long nixos-config
            # evaluation. Each is capped at memory_limit_mb (24 GiB); rofl-15 has 62 GiB.
            max_concurrent_evals = 2;
            # Circus evaluates the jobsets of one project one after another, so
            # nixos-config only gets faster within an evaluation: two evix workers
            # split its hosts. One evaluation with one worker peaked at 8.7 GB.
            eval_workers = 2;
            # circusJobs (about 245 attributes, 26 hosts) on a shared host.
            nix_timeout = 60 * 60;
            # The Nix worker aborts when large desktop evaluations reach a 20 GiB data limit.
            memory_limit_mb = 24576;
            # aarch64 only once the GitHub Actions agents exist.
            systems = [ "x86_64-linux" ] ++ lib.optional cfg.githubActionsAgents.enable "aarch64-linux";

          };

          # Outputs live in the S3 cache. With the 30-day default, the roots pin
          # nearly the whole store, and nix-gc frees nothing.
          gc = {
            max_age_days = 1;
            # Each cycle that drops roots also collects garbage; hourly is too often.
            cleanup_interval = 6 * 60 * 60;
          };

          queue_runner = {
            # Agents only (see allowLocalBuilds).
            workers = 0;
            local_systems = [ ];
            build_timeout = 12 * 60 * 60;
            scheduling_strategy = "dynamic";
            # Stop dispatching to a builder under pressure, so nixbot's builds
            # on the shared nodes keep priority.
            psi_threshold = 60.0;
            rpc = {
              # Reachable only on the trusted tailnet interfaces; the public
              # firewall does not open it.
              bind = "[::]:${toString rpcPort}";
              # TLS with the tailnet vhost's ACME certificate (DNS-01), which
              # Agents verify against the system roots. The certificate is loaded
              # at startup, so renewals restart the queue runner.
              tls = {
                cert_file = "${tailnetCertDir}/fullchain.pem";
                key_file = "${tailnetCertDir}/key.pem";
              };
              cache_substituter = "https://${agentHost}/nix-cache/";
              cache_public_key = cfg.settings.signing.public_key;
            };
          };

          cache = {
            enabled = true;
            cache_url = "https://${agentHost}/nix-cache/";
          };

          signing = {
            enabled = true;
            key_file = secret "cache-signing-key";
          };

          declarative = {
            projects = lib.mapAttrsToList (name: project: {
              inherit name;
              repository_url = "https://github.com/${project.repository}";
              jobsets = lib.mapAttrsToList (
                jobName: job:
                {
                  name = jobName;
                  inherit (job) branch;
                  nix_expression = job.expression;
                  only_build_latest = job.onlyBuildLatest;
                }
                // lib.optionalAttrs (job.systems != null) { inherit (job) systems; }
                // lib.optionalAttrs (job.triggerMode != null) { trigger_mode = job.triggerMode; }
                // lib.optionalAttrs (job.checkInterval != null) { check_interval = job.checkInterval; }
              ) project.jobsets;
              webhooks = lib.optional cfg.githubWebhook.enable {
                forge_type = "github";
                secret_file = secret "github-webhook-secret";
              };
            }) cfg.projects;
            api_keys = [
              {
                name = "admin";
                role = "admin";
                key_file = secret "admin-api-key";
              }
            ]
            ++ lib.optional cfg.rworkerPool.enable {
              # Demand checks of the rworker pool autoscaler: read only.
              name = "rworker-autoscaler";
              role = "read-only";
              key_file = secret "autoscaler-api-key";
            }
            ++ lib.optional cfg.priorityNudger.enable {
              name = "extras-priority-nudger";
              role = "bump-to-front";
              key_file = secret "priority-api-key";
            };

          };
        };
      };

      circus-extras = {
        enable = true;
        circusUrl = "http://127.0.0.1:${toString serverPort}";
        userSessions = true;
        # Index for narinfo prefix lookups and a higher LimitNOFILE for circus-server.
        # The Circus module sets 1048576 itself now; equal values merge, different ones conflict.
        serverTuning = {
          enable = true;
          openFilesLimit = 1048576;
        };
        # Reused builds point at the producing build's log, which Circus stops serving
        # once that build is pruned: the dashboard reads the file itself.
        circusLogs.group = "circus-logs";
        # README badges (/badge/<repo>.svg), read with apiKeyFile.
        publicBadges = cfg.rworkerPool.enable || cfg.githubWebhook.enable;
        # Bump-to-front buttons, for users whose own Circus role allows it.
        bumpKeyFile = lib.mkIf cfg.priorityNudger.enable (secret "priority-api-key");
        priorityNudger = lib.mkIf cfg.priorityNudger.enable {
          enable = true;
          keyFile = secret "priority-api-key";
          psiThreshold = cfg.settings.queue_runner.psi_threshold;
        };
        effectsDirectory = lib.mkIf cfg.effects.enable "/var/lib/circus-effects/public-status";
        effectsGroup = lib.mkIf cfg.effects.enable "circus-effects-dashboard";
        apiKeyFile = lib.mkIf (cfg.rworkerPool.enable || cfg.githubWebhook.enable) (
          secret "autoscaler-api-key"
        );
        autoscaler = lib.mkIf cfg.rworkerPool.enable {
          enable = true;
          workerKeyFile = secret "admin-api-key";
          keyFile = secret "autoscaler-api-key";
          extraArgs = lib.optionals (cfg.hostOutputs.project != null) [
            "--exact-output-project"
            cfg.hostOutputs.project
          ];
          nativeArm = lib.mkIf cfg.githubActionsAgents.enable {
            enable = true;
            kvm = cfg.githubActionsAgents.kvm.enable;
            inherit (cfg.githubApp) repository;
            githubTokenFile = cfg.githubApp.tokenFile;
            workerJoinTokenFile = secret "native-agent-join-token";
            maxWorkers = 8;
          };
        };
      };

      monit.checks = {
        circus-server = {
          type = "host";
          address = "127.0.0.1";
          group = "services";
          restartUnit = "circus-server";
          # /health also depends on evaluator and queue-runner heartbeats.
          # Check the listener so their startup cannot restart the server.
          conditions = ''
            if failed
              port ${toString serverPort}
              with timeout 15 seconds
              for 3 cycles
            then restart
            if 3 restarts within 15 cycles then alert
          '';
        };
        circus-queue-runner = {
          type = "program";
          path = "${pkgs.systemd}/bin/systemctl is-active circus-queue-runner";
          group = "services";
          restartUnit = "circus-queue-runner";
          conditions = ''
            if status > 0 for 3 cycles then restart
            if 3 restarts within 15 cycles then alert
          '';
        };
        circus-evaluator = {
          type = "program";
          path = "${pkgs.systemd}/bin/systemctl is-active circus-evaluator";
          group = "services";
          restartUnit = "circus-evaluator";
          conditions = ''
            if status > 0 for 3 cycles then restart
            if 3 restarts within 15 cycles then alert
          '';
        };
      };
    };

    systemd.services = {
      circus-server.serviceConfig = {
        MemoryMax = "2G";
      };
      circus-queue-runner = {
        # Upstream Requires= the server, so every server restart (a project
        # added to the declarative config, say) took the queue-runner down
        # too and reset its running builds. Keep only the ordering. The worker
        # policy stays required (./worker-policy.nix).
        requires = lib.mkForce [
          "postgresql.target"
          "circus-extras-worker-policy.service"
        ];
        wants = [ "circus-server.service" ];
        serviceConfig = {
          EnvironmentFile = config.sops.templates."circus-queue-runner.env".path;
          # Verifies and signs agent outputs (downloads uploaded NARs back).
          MemoryMax = "4G";
          CPUQuota = "200%";
        };
      };
      circus-evaluator = {
        serviceConfig = {
          # Reads the system nix.conf's private-GitHub token include
          # (profiles/base/nix/secrets.nix, group nix-access-tokens).
          SupplementaryGroups = [ "nix-access-tokens" ];
          # Two evaluations with two Nix workers each, plus the coordinator.
          MemoryHigh = "36G";
          MemoryMax = "40G";
          CPUQuota = "800%";
          CPUWeight = 100;
          IOWeight = 50;
          # Best effort: a failure here must not keep the evaluator down.
          ExecStartPre = [
            "-${removeStaleRefLocks}"
            "-${repackEvaluatorGitCache}"
          ];
        };
      };
      circus-evaluator-git-cache-repack = {
        description = "Repack the Circus evaluator's Nix git cache";
        serviceConfig = {
          Type = "oneshot";
          User = "circus-evaluator";
          Group = "circus-evaluator";
          ExecStart = repackEvaluatorGitCache;
          CPUQuota = "200%";
          Nice = 10;
          IOSchedulingClass = "idle";
        };
      };
    };

    systemd.timers.circus-evaluator-git-cache-repack = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "hourly";
        RandomizedDelaySec = "5m";
        Persistent = true;
      };
    };

    users.groups = {
      # Owned by profiles/base/nix/secrets.nix; declared here too so the
      # evaluator's membership does not depend on which lands first.
      nix-access-tokens = { };
    };
  };
}
