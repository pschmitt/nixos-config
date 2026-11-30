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

  # Public dashboard behind Authelia, and the tailnet-only vhost (and its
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

  poolPolicy = lib.concatMap (
    project:
    let
      inherit (project) workers;
    in
    lib.optional (workers.nativeArm || workers.qemuArm || workers.nativeKvm) {
      repository_url = "https://github.com/${project.repository}";
      native_arm = cfg.githubActionsAgents.enable && workers.nativeArm;
      qemu_arm = cfg.qemuOverflow.enable && workers.qemuArm;
      arm_pull_requests = cfg.githubActionsAgents.enable && workers.armPullRequests;
      native_kvm = cfg.githubActionsAgents.kvm.enable && workers.nativeKvm;
      kvm_pull_requests = cfg.githubActionsAgents.kvm.enable && workers.kvmPullRequests;
    }
  ) (lib.attrValues cfg.projects);
  poolPolicyFile = (pkgs.formats.json { }).generate "circus-worker-policy.json" poolPolicy;
  s3ReadCredentials = config.sops.templates.niks3-client-credentials.path or null;

  s3KeyIdEnv = lib.optionalString cfg.s3Upload.enable ''
    CIRCUS_CACHE_UPLOAD__S3__ACCESS_KEY_ID=${placeholder "s3/access-key-id"}
  '';
in
{
  imports = [
    inputs.circus.nixosModules.circus
    inputs.circus-extras.nixosModules.default
    ./agent.nix
    ./artifact-bridge
    ./consumer-builds
    ./effects
    (import ./github.nix { inherit publicHost; })
    (import ./nginx.nix { inherit publicHost buildHost tailnetHost; })
  ];

  options.services.circus = {
    projects = lib.mkOption {
      default = { };
      description = "Circus projects and their integration settings, keyed by Circus project name.";
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, ... }: {
            options = {
              repository = lib.mkOption {
                type = lib.types.strMatching "[A-Za-z0-9-]+/[A-Za-z0-9_.-]+";
                default = "pschmitt/${name}";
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
                  default = [ "main" ];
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
      the one-worker ARM overflow fallback after the QEMU image is available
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

    s3Upload.enable = lib.mkEnableOption ''
      presigned S3 upload of build outputs (bucket from the private
      tofu/circus-cache.tf, keys in the host secrets circus/s3/*)
    '';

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
        # Password of the declarative dashboard user pschmitt.
        "circus/users/pschmitt-password" = config.sops.mkHostSecret { };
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
      // lib.optionalAttrs cfg.s3Upload.enable {
        "circus/s3/access-key-id" = config.sops.mkHostSecret { };
        "circus/s3/secret-access-key" = config.sops.mkHostSecret { };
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
        "circus-queue-runner.env".content = ''
          CIRCUS_QUEUE_RUNNER__RPC__JOIN_TOKENS="[{ name = 'rofl', token_hash = '${placeholder "agent-join-token-sha256"}' }${lib.optionalString cfg.rworkerPool.enable ", { name = 'rworker-pool', token_hash = '${placeholder "pool-join-token-sha256"}' }"}${lib.optionalString cfg.githubActionsAgents.enable ", { name = 'github-native', token_hash = '${placeholder "native-agent-join-token-sha256"}' }"}]"
        ''
        + s3KeyIdEnv;
        # The server presigns S3 GETs for cache downloads.
        "circus-server.env".content = s3KeyIdEnv;

      };
    };

    services = {
      postgresql.ensureUsers = lib.optional (cfg.githubActionsAgents.pullRequestAuthorIdsFile != null) {
        name = "circus-extras-github-webhook";
      };
      circus = {
        enable = true;
        server.enable = true;
        evaluator.enable = true;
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
            require_locked_flake = true;
            max_concurrent_evals = 1;
            eval_workers = 1;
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
            # Public half of circus/cache-signing-key.
            public_key = "circus.brkn.lol-1:rib6EG6ItgQJbo9J+P5pNw6FK5UG9VzW0foZyhXlyeg=";
          };

          cache_upload = lib.mkIf cfg.s3Upload.enable {
            enabled = true;
            # Artifact consumers must not see a successful build whose output
            # never reached the shared cache.
            fail_build_on_upload_error = true;
            # niks3's bucket, under its own prefix: Circus never writes the
            # bucket root niks3 serves, and both garbage collectors only
            # delete keys from their own database, never by listing.
            store_uri = "s3://nix-cache-brkn-lol";
            compression = "zstd";
            s3 = {
              # Same OpenStack RGW as niks3 (region as its S3 location API says).
              region = "default";
              prefix = "circus";
              endpoint_url = "https://s3.openstack.de-west-01.wiit-cloud.io";
              use_path_style = true;
              secret_access_key_file = secret "s3/secret-access-key";
            };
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
                  only_build_latest = true;
                }
                // lib.optionalAttrs (job.systems != null) { inherit (job) systems; }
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
            };
            # Dashboard login (rbw entry circus.brkn.lol); the server applies
            # Circus' password policy to it.
            users = [
              {
                username = "pschmitt";
                email = "pschmitt@${config.domains.main}";
                full_name = "Philipp Schmitt";
                role = "admin";
                password_file = secret "users/pschmitt-password";
              }
            ];
          };
        };
      };

      circus-extras = {
        enable = true;
        circusUrl = "http://127.0.0.1:${toString serverPort}";
        userSessions = true;
        effectsDirectory = lib.mkIf cfg.effects.enable "/var/lib/circus-effects/public-status";
        effectsGroup = lib.mkIf cfg.effects.enable "circus-effects-dashboard";
        apiKeyFile = lib.mkIf (cfg.rworkerPool.enable || cfg.githubWebhook.enable) (
          secret "autoscaler-api-key"
        );
        s3Cache = lib.mkIf (cfg.s3Upload.enable && s3ReadCredentials != null) {
          enable = true;
          credentialsFile = s3ReadCredentials;
          profile = "niks3";
          bucket = lib.removePrefix "s3://" cfg.settings.cache_upload.store_uri;
          endpoint = cfg.settings.cache_upload.s3.endpoint_url;
          inherit (cfg.settings.cache_upload.s3) region;
        };
        autoscaler = lib.mkIf cfg.rworkerPool.enable {
          enable = true;
          workerKeyFile = secret "admin-api-key";
          keyFile = secret "autoscaler-api-key";
          extraArgs = [
            "--exact-output-project"
            "nixos-config"
          ];
          nativeArm = lib.mkIf cfg.githubActionsAgents.enable {
            enable = true;
            kvm = cfg.githubActionsAgents.kvm.enable;
            inherit (cfg.githubApp) repository;
            githubTokenFile = cfg.githubApp.tokenFile;
            workerJoinTokenFile = secret "native-agent-join-token";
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

    systemd.services = lib.mkMerge [
      (lib.mkIf cfg.githubActionsAgents.enable {
        circus-extras-worker-policy =
          let
            psql = lib.getExe' config.services.postgresql.package "psql";
            tool = lib.getExe' config.services.circus-extras.package "circus-seed-approvals";
            pg = [
              psql
              "-X"
              "--no-password"
              "--quiet"
              "--set"
              "ON_ERROR_STOP=1"
              "--dbname"
              "circus"
            ];
          in
          {
            description = "Apply Circus Extras worker admission policy";
            after = [
              "postgresql-setup.service"
              "circus-github-token.service"
            ];
            requires = [
              "postgresql-setup.service"
              "circus-github-token.service"
            ];
            before = [
              "circus-evaluator.service"
              "circus-queue-runner.service"
            ];
            requiredBy = [
              "circus-evaluator.service"
              "circus-queue-runner.service"
            ];
            restartTriggers = [ poolPolicyFile ];
            serviceConfig = {
              Type = "oneshot";
              User = "postgres";
              RemainAfterExit = true;
              LoadCredential = [
                "github:${cfg.githubApp.tokenFile}"
              ]
              ++ lib.optional (
                cfg.githubActionsAgents.pullRequestAuthorIdsFile != null
              ) "authors:${cfg.githubActionsAgents.pullRequestAuthorIdsFile}";
              ExecStart = map lib.escapeShellArgs [
                (
                  pg
                  ++ [
                    "--file"
                    "${inputs.circus-extras}/ops/arm-assignment.sql"
                  ]
                )
                (
                  pg
                  ++ [
                    "--set"
                    "repositories=${builtins.toJSON poolPolicy}"
                    "--file"
                    "${inputs.circus-extras}/ops/configure-pools.sql"
                  ]
                )
                (
                  [
                    tool
                    "--psql"
                    psql
                    "--policy-file"
                    poolPolicyFile
                    "--github-token-file"
                    "%d/github"
                  ]
                  ++ lib.optionals (cfg.githubActionsAgents.pullRequestAuthorIdsFile != null) [
                    "--author-file"
                    "%d/authors"
                  ]
                )
              ];
            };
          };
      })
      {
        circus-server.serviceConfig = {
          EnvironmentFile = config.sops.templates."circus-server.env".path;
          MemoryMax = "2G";
        };
        circus-queue-runner.serviceConfig = {
          EnvironmentFile = config.sops.templates."circus-queue-runner.env".path;
          # Verifies and signs agent outputs (downloads uploaded NARs back).
          MemoryMax = "4G";
          CPUQuota = "200%";
        };
        circus-evaluator = {
          after = lib.optional (
            cfg.s3Upload.enable && s3ReadCredentials != null
          ) "circus-extras-s3-cache.service";
          wants = lib.optional (
            cfg.s3Upload.enable && s3ReadCredentials != null
          ) "circus-extras-s3-cache.service";
          environment = {
            NIX_CONFIG = ''
              pure-eval = true
              ${lib.optionalString (cfg.s3Upload.enable && s3ReadCredentials != null) ''
                extra-substituters = http://127.0.0.1:${toString config.services.circus-extras.s3Cache.port}
              ''}
            '';
          };
          serviceConfig = {
            # Reads the system nix.conf's private-GitHub token include
            # (profiles/base/nix/secrets.nix, group nix-access-tokens).
            SupplementaryGroups = [ "nix-access-tokens" ];
            # Allow a 24 GiB Nix worker plus the evaluator coordinator.
            MemoryHigh = "26G";
            MemoryMax = "30G";
            CPUQuota = "800%";
            CPUWeight = 100;
            IOWeight = 50;
          };
        };
      }

    ];

    users.groups = {
      # Owned by profiles/base/nix/secrets.nix; declared here too so the
      # evaluator's membership does not depend on which lands first.
      nix-access-tokens = { };
    };
  };
}
