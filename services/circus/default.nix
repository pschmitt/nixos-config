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
  faviconLocation = {
    alias = ./favicon.ico;
    authelia = false;
  };

  secret = name: config.sops.secrets."circus/${name}".path;
  placeholder = name: config.sops.placeholder."circus/${name}";

  # NetBird and Tailscale (trusted interfaces on the build nodes): the
  # tailnet vhost only answers clients from these ranges.
  tailnetRanges = [
    "100.64.0.0/10"
    "fd7a:115c:a1e0::/48"
    "fd8d:fa54:9081::/48"
  ];

  dashboardLocation = tailnetOnly: methods: uri: {
    proxyPass = "http://127.0.0.1:${toString serverPort}${uri}";
    proxyWebsockets = true;
    recommendedProxySettings = false;
    extraConfig = ''
      proxy_set_header Host ${buildHost};
      proxy_set_header X-Forwarded-Host ${buildHost};
      proxy_set_header X-Forwarded-Proto https;
    ''
    + lib.optionalString tailnetOnly ''
      ${lib.concatMapStrings (range: "allow ${range};\n") tailnetRanges}
      deny all;
    ''
    + ''
      limit_except ${methods} { deny all; }
    '';
  };

  dashboardLocations =
    tailnetOnly:
    let
      get = dashboardLocation tailnetOnly "GET";
      stream = get "";
    in
    {
      "/".return = "404";
      "= /dash" = get "/dash";
      "= /builds".return = "302 https://${publicHost}/builds";
      "~ \"^/dash/project/[0-9a-f-]{36}$\"" = get "";
      "= /simple".return = "302 /dash$is_args$args";
      "~ \"^/simple/project/(?<legacy_project_id>[0-9a-f-]{36})$\"".return =
        "302 /dash/project/$legacy_project_id$is_args$args";
      "= /login" = dashboardLocation tailnetOnly "GET POST" "/login";
      "^~ /_topcoat/" = get "";
      "^~ /static/" = get "";
      "~ \"^/build/[0-9a-f-]{36}/log$\"" = get "";
      "~ \"^/api/v1/builds/[0-9a-f-]{36}/log/stream$\"" = stream // {
        extraConfig = stream.extraConfig + "proxy_buffering off;\n";
      };
    };

  # The infrastructure project, which has its own jobset and build policy.
  repositoryUrl = "https://github.com/pschmitt/nixos-config";

  # GitHub App installation token, refreshed by circus-github-token below.
  # Circus reads it on every status (pschmitt/circus), so it is passed as a
  # path the services read live, not as a *_file setting, which the upstream
  # module would turn into a systemd credential copied once at start.
  githubTokenDir = "/run/circus-github-token";
  githubTokenFile = "${githubTokenDir}/token";
  githubAuthRepositories = map (project: project.repository) (
    lib.filter (project: project.privateGit) (lib.attrValues cfg.projects)
  );
  # Nix's canonical GitHub tarball fetch needs a token for private project
  # sources; the minter writes a path-scoped extra-access-tokens config here.
  githubNixConfigFile = "${githubTokenDir}/nix-extra.conf";
  githubTokenGroup = "circus-github-token";
  githubTokenMinter = inputs.circus-extras.lib.githubTokenMinter pkgs;
  githubGitConfig = pkgs.writeText "circus-github.gitconfig" ''
    [credential "https://github.com"]
      useHttpPath = true
      helper = !${
        lib.escapeShellArgs (
          [
            (lib.getExe' config.services.circus-extras.package "circus-git-credential")
            "--nix-config-file"
            githubNixConfigFile
          ]
          ++ lib.concatMap (repo: [
            "--repository"
            repo
          ]) (lib.unique githubAuthRepositories)
        )
      }
  '';
  externalGithubComments =
    cfg.githubWebhook.externalRouter && cfg.githubApp.enable && cfg.githubStatuses.enable;
  # Units that send notifications: they get the token's group and its path.
  notifyingUnits = [
    "circus-evaluator"
    "circus-queue-runner"
  ];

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

  # The host's nix.conf snippet with the git.wiit.one token (private config,
  # root-only like nixbot's): the evaluator fetches GitLab flake inputs with
  # it. Agents only realise derivations through the root nix-daemon, which
  # already includes it.
  gitlabNixConf = config.sops.templates.nix-access-token-gitlab.path or null;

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
    externalDashboard.enable = lib.mkEnableOption "the standalone build dashboard";
    externalAutoscaler.enable = lib.mkEnableOption "the standalone rworker demand and worker API";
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

    githubStatuses.enable = lib.mkEnableOption ''
      commit statuses (context circus/<job>) on GitHub, using the GitHub App
      token (githubApp) or else the token in the host secret
      circus/github-status-token
    '';

    githubApp = {
      enable = lib.mkEnableOption ''
        authenticating to GitHub as a GitHub App: a timer mints installation
        tokens from the host secrets circus/github-app/app-id and
        circus/github-app/private-key
      '';
      repository = lib.mkOption {
        type = lib.types.str;
        default = lib.removePrefix "https://github.com/" repositoryUrl;
        description = "owner/repo whose App installation the tokens are minted for.";
      };
    };

    githubWebhook.enable = lib.mkEnableOption ''
      the GitHub webhook endpoint (pull-request evaluations), signed with the
      host secret circus/github-webhook-secret
    '';
    githubWebhook.externalRouter = lib.mkEnableOption "GitHub App delivery routing in Circus Extras";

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
        assertion = !cfg.externalAutoscaler.enable || cfg.rworkerPool.enable;
        message = "services.circus.externalAutoscaler requires services.circus.rworkerPool.";
      }
      {
        assertion =
          !cfg.githubWebhook.externalRouter || (cfg.githubWebhook.enable && cfg.rworkerPool.enable);
        message = "The external GitHub App router requires GitHub webhooks and the read-only rworker API key.";
      }
      {
        assertion =
          cfg.allowLocalBuilds
          || (cfg.settings.queue_runner.workers == 0 && cfg.settings.queue_runner.local_systems == [ ]);
        message = "services.circus: the queue-runner must not build locally (workers = 0, local_systems = []).";
      }
      {
        assertion =
          !cfg.githubActionsAgents.enable || (cfg.githubApp.enable && cfg.externalAutoscaler.enable);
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
      // lib.optionalAttrs cfg.githubWebhook.enable {
        "circus/github-webhook-secret" = config.sops.mkHostSecret { };
      }
      // lib.optionalAttrs (cfg.githubStatuses.enable && !cfg.githubApp.enable) {
        # Fine-grained token: commit statuses read/write on pschmitt/nixos-config.
        "circus/github-status-token" = config.sops.mkHostSecret { };
      }
      // lib.optionalAttrs cfg.githubApp.enable {
        # App id and private key (PEM) of the GitHub App circus-pschmitt.
        "circus/github-app/app-id" = config.sops.mkHostSecret { };
        "circus/github-app/private-key" = config.sops.mkHostSecret { };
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
              # agents verify against the system roots: GitHub Actions agents
              # send their OIDC token across this, and Circus refuses a
              # plaintext runner URL for them. The certificate is loaded at
              # start; renewals restart the queue-runner (security.acme below).
              tls = {
                cert_file = "${tailnetCertDir}/fullchain.pem";
                key_file = "${tailnetCertDir}/key.pem";
              };
              cache_substituter = "https://${agentHost}/nix-cache/";
              cache_public_key = cfg.settings.signing.public_key;
            }
            // lib.optionalAttrs cfg.githubActionsAgents.enable {
              oidc = {
                issuer = "https://token.actions.githubusercontent.com";
                audiences = [ "circus-agent" ];
                allowed_repositories = [ "pschmitt/nixos-config" ];
                allowed_subject_prefixes = [ "repo:pschmitt/nixos-config:ref:refs/heads/main" ];
                allowed_workflow_refs = [
                  "pschmitt/nixos-config/.github/workflows/circus-builder.yml@refs/heads/main"
                ]
                ++ lib.optional (
                  cfg.githubActionsAgents.pullRequestAuthorIdsFile != null
                ) "pschmitt/nixos-config/.github/workflows/circus-pr-builder.yml@refs/heads/main"
                ++ lib.optional (
                  cfg.githubActionsAgents.kvm.enable && cfg.githubActionsAgents.pullRequestAuthorIdsFile != null
                ) "pschmitt/nixos-config/.github/workflows/circus-pr-kvm-builder.yml@refs/heads/main";
              };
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

          outbound.allow_internal = lib.optional (
            cfg.githubStatuses.enable && cfg.githubApp.enable
          ) "127.0.0.1";

          notifications = lib.mkIf cfg.githubStatuses.enable (
            {
              enable_retry_queue = true;
            }
            // lib.optionalAttrs cfg.githubApp.enable {
              webhook_url = "http://127.0.0.1:${toString config.services.circus-extras.githubStatuses.port}/github-build-status";
            }
            // lib.optionalAttrs (!cfg.githubApp.enable) {
              github_token_file = secret "github-status-token";
            }
          );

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

      circus-extras =
        lib.mkIf
          (cfg.externalDashboard.enable || cfg.externalAutoscaler.enable || cfg.githubWebhook.externalRouter)
          {
            enable = cfg.externalDashboard.enable;
            circusUrl = "http://127.0.0.1:${toString serverPort}";
            userSessions = true;
            effectsDirectory = lib.mkIf cfg.effects.enable "/var/lib/circus-effects/public-status";
            effectsGroup = lib.mkIf cfg.effects.enable "circus-effects-dashboard";
            apiKeyFile = lib.mkIf (cfg.externalAutoscaler.enable || cfg.githubWebhook.externalRouter) (
              secret "autoscaler-api-key"
            );
            githubWebhook = lib.mkIf cfg.githubWebhook.externalRouter {
              enable = true;
              secretFile = secret "github-webhook-secret";
              approvalAuthorFile = cfg.githubActionsAgents.pullRequestAuthorIdsFile;
            };
            githubComments = lib.mkIf externalGithubComments {
              enable = true;
              tokenFile = githubTokenFile;
              publicUrl = "https://${publicHost}";
              author = "circus-pschmitt[bot]";
            };
            githubStatuses = lib.mkIf (cfg.githubStatuses.enable && cfg.githubApp.enable) {
              enable = true;
              tokenFile = githubTokenFile;
              tokenGroup = githubTokenGroup;
            };
            s3Cache = lib.mkIf (cfg.s3Upload.enable && s3ReadCredentials != null) {
              enable = true;
              credentialsFile = s3ReadCredentials;
              profile = "niks3";
              bucket = lib.removePrefix "s3://" cfg.settings.cache_upload.store_uri;
              endpoint = cfg.settings.cache_upload.s3.endpoint_url;
              inherit (cfg.settings.cache_upload.s3) region;
            };
            autoscaler = lib.mkIf cfg.externalAutoscaler.enable {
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
                inherit githubTokenFile;
                workerJoinTokenFile = secret "native-agent-join-token";
              };
            };
          };

      nginx.virtualHosts = {
        ${publicHost} = {
          enableACME = true;
          forceSSL = true;
          authelia = {
            enable = true;
            # The authz endpoint is on another host: resolve it at runtime.
            resolver.addresses =
              if config.networking.nameservers != [ ] then config.networking.nameservers else [ "127.0.0.53" ];
          };
          locations = {
            "= /favicon.ico" = faviconLocation;
            # The flow cookie is scoped to the host that starts OIDC. Start
            # on the callback host even when following a public dashboard link.
            "= /api/v1/auth/oidc/authelia" = lib.mkIf ((cfg.settings.oauth.oidc or { }) ? authelia) {
              return = "302 https://${buildHost}/api/v1/auth/oidc/authelia$is_args$args";
              authelia = false;
            };
            "/" = {
              proxyPass = "http://127.0.0.1:${toString serverPort}";
              proxyWebsockets = true;
            };
          }
          // lib.optionalAttrs ((cfg.settings.oauth.oidc or { }) ? authelia-main) {
            "= /login" = {
              proxyPass = "http://127.0.0.1:${toString serverPort}";
              extraConfig = ''
                set $circus_login_mode "$request_method:$arg_error:$arg_local";
                if ($circus_login_mode = "GET::") {
                  return 302 /api/v1/auth/oidc/authelia-main$is_args$args;
                }
              '';
            };
            "= /api/v1/auth/oidc/authelia-main" = {
              proxyPass = "http://127.0.0.1:${toString serverPort}";
              authelia = false;
            };
            "= /api/v1/auth/oidc/authelia-main/callback" = {
              proxyPass = "http://127.0.0.1:${toString serverPort}";
              authelia = false;
              extraConfig = "access_log off;\n";
            };
          }
          // lib.optionalAttrs cfg.githubWebhook.enable {
            # GitHub cannot log in; Circus checks the HMAC signature.
            "/api/v1/webhooks/" = {
              proxyPass = "http://127.0.0.1:${toString serverPort}";
              authelia = false;
            };
          }
          // lib.optionalAttrs cfg.githubWebhook.externalRouter {
            "= /api/v1/webhooks/github" = {
              proxyPass = "http://127.0.0.1:${toString config.services.circus-extras.githubWebhook.port}";
              authelia = false;
            };
          };
        };

        ${buildHost} =
          let
            oidc = (config.services.circus.settings.oauth.oidc or { }) ? authelia;
            login = dashboardLocation false "GET POST" "/login";
            external = {
              "/" = {
                proxyPass = "http://127.0.0.1:${toString config.services.circus-extras.port}";
                extraConfig = ''
                  proxy_buffering off;
                  proxy_read_timeout 120s;
                '';
              };
              "= /login" = login;
              "= /builds".return = "302 https://${publicHost}/builds";
            };
            builtin = dashboardLocations false // {
              "~ \"^/build/(?<circus_build_id>[0-9a-f-]{36})$\"".return =
                "302 /build/$circus_build_id/log$is_args$args";

              # Topcoat opens its WebSocket on the origin root.
              "= /" =
                let
                  live = dashboardLocation false "GET" "/_build-live";
                in
                live
                // {
                  extraConfig = live.extraConfig + ''
                    if ($http_upgrade != "websocket") { return 302 /dash; }
                  '';
                };
            };
          in
          {
            enableACME = true;
            forceSSL = true;
            authelia = {
              enable = true;
              resolver.addresses =
                if config.networking.nameservers != [ ] then config.networking.nameservers else [ "127.0.0.53" ];
            };
            locations =
              lib.mapAttrs (_: location: location // lib.optionalAttrs oidc { authelia = false; }) (
                (if cfg.externalDashboard.enable then external else builtin)
                // {
                  "= /favicon.ico" = faviconLocation;
                }
                // lib.optionalAttrs oidc {
                  "= /api/v1/auth/oidc/authelia" = dashboardLocation false "GET" "";
                  "= /api/v1/auth/oidc/authelia/callback" =
                    let
                      callback = dashboardLocation false "GET" "";
                    in
                    callback
                    // {
                      extraConfig = callback.extraConfig + "access_log off;\n";
                    };
                }
              )
              // lib.optionalAttrs oidc {
                # Circus protects dashboard data with its OIDC session. Keep
                # explicit local login and sign-in errors behind Authelia.
                "= /login" = login // {
                  authelia = true;
                  extraConfig = login.extraConfig + ''
                    set $circus_login_mode "$request_method:$arg_error:$arg_local";
                    if ($circus_login_mode = "GET::") {
                      return 302 /api/v1/auth/oidc/authelia$is_args$args;
                    }
                  '';
                };
              };
          };

        # Binary cache for agents: tailnet clients only, no SSO (Nix cannot
        # log in). The server only serves paths Circus built or evaluated.
        ${tailnetHost} = {
          # Also in the certificate, which the queue-runner's RPC serves.
          serverAliases = lib.remove tailnetHost (config.domains.meshHosts "circus");
          enableACME = true;
          forceSSL = true;
          authelia = {
            enable = true;
            resolver.addresses =
              if config.networking.nameservers != [ ] then config.networking.nameservers else [ "127.0.0.53" ];
          };
          locations =
            (
              if cfg.externalDashboard.enable then
                lib.filterAttrs (name: _: lib.hasInfix "/api/v1/" name) (dashboardLocations true)
                // {
                  "/".return = "404";
                  "= /dash".return = "302 https://${buildHost}/";
                  "= /simple".return = "302 https://${buildHost}/";
                  "= /builds".return = "302 https://${publicHost}/builds";
                  "~ \"^/(dash|simple)/project/[0-9a-f-]{36}$\"".return = "302 https://${buildHost}$request_uri";
                  "~ \"^/build/[0-9a-f-]{36}/log$\"".return = "302 https://${buildHost}$request_uri";
                }
              else
                dashboardLocations true
                // {
                  # Ordinary requests cannot use the restricted renderer.
                  "= /_build-live" =
                    let
                      live = dashboardLocation true "GET" "/_build-live";
                    in
                    live
                    // {
                      extraConfig = live.extraConfig + ''
                        if ($http_upgrade != "websocket") { return 404; }
                      '';
                    };
                }
            )
            // {
              "/nix-cache/" = {
                proxyPass = "http://127.0.0.1:${toString serverPort}";
                authelia = false;
                extraConfig = ''
                  ${lib.concatMapStrings (range: "allow ${range};\n") tailnetRanges}
                  deny all;
                '';
              };
              "~ ^/job/nixos-config/main/hosts\\.[a-z0-9-]+/latest$" = {
                proxyPass = "http://127.0.0.1:${
                  toString (
                    if cfg.externalAutoscaler.enable then config.services.circus-extras.autoscaler.port else serverPort
                  )
                }";
                authelia = false;
                extraConfig = ''
                  ${lib.concatMapStrings (range: "allow ${range};\n") tailnetRanges}
                  deny all;
                  if ($arg_commit !~ "^[0-9a-f]{40}$") { return 400; }
                '';
              };
            }
            // lib.optionalAttrs cfg.rworkerPool.enable (
              lib.genAttrs
                (
                  [
                    "= /api/v1/operator/queue"
                    "= /api/v1/operator/workers"
                  ]
                  ++ lib.optional cfg.githubActionsAgents.enable "= /api/v1/operator/native-worker"
                )
                (_: {
                  # The autoscaler checks demand and assigned jobs with an API key.
                  proxyPass = "http://127.0.0.1:${
                    toString (
                      if cfg.externalAutoscaler.enable then config.services.circus-extras.autoscaler.port else serverPort
                    )
                  }";
                  extraConfig = ''
                    ${lib.concatMapStrings (range: "allow ${range};\n") tailnetRanges}
                    deny all;
                  '';
                })
            );
        };
      };

      monit.checks = {
        circus-github-token = lib.mkIf cfg.githubApp.enable {
          type = "file";
          path = githubTokenFile;
          group = "services";
          restartUnit = "circus-github-token";
          conditions = ''
            if timestamp > 70 minutes then restart
            if 3 restarts within 10 cycles then alert
          '';
        };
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

    # The queue-runner's RPC serves the tailnet vhost's certificate: restart it
    # on renewal, since Circus loads the certificate once at start.
    security.acme.certs.${tailnetHost}.reloadServices = [ "circus-queue-runner.service" ];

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
                "github:${githubTokenFile}"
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
          }
          // lib.optionalAttrs (cfg.githubApp.enable && githubAuthRepositories != [ ]) {
            GIT_CONFIG_GLOBAL = githubGitConfig;
            GIT_TERMINAL_PROMPT = "0";
          }
          // lib.optionalAttrs (cfg.githubApp.enable || gitlabNixConf != null) {
            # The scoped App token covers the configured private projects.
            # The global GitHub PAT remains the fallback for other inputs.
            NIX_USER_CONF_FILES = lib.concatStringsSep ":" (
              lib.optional cfg.githubApp.enable githubNixConfigFile
              ++ lib.optional (gitlabNixConf != null) "/run/credentials/circus-evaluator.service/nix-gitlab"
            );
          };
          serviceConfig = {
            # Reads the system nix.conf's private-GitHub token include
            # (profiles/base/nix/secrets.nix, group nix-access-tokens).
            SupplementaryGroups = [ "nix-access-tokens" ];
            LoadCredential = lib.optional (gitlabNixConf != null) "nix-gitlab:${gitlabNixConf}";
            # Allow a 24 GiB Nix worker plus the evaluator coordinator.
            MemoryHigh = "26G";
            MemoryMax = "30G";
            CPUQuota = "800%";
            CPUWeight = 100;
            IOWeight = 50;
          };
        };
      }

      (lib.mkIf cfg.githubApp.enable (
        {
          circus-github-token = {
            description = "Mint a GitHub App installation token for Circus";
            wants = [ "network-online.target" ];
            after = [ "network-online.target" ];
            # Refresh before the notifying services start, without making them
            # depend on GitHub: a failed mint only delays statuses.
            before = map (unit: "${unit}.service") notifyingUnits;
            serviceConfig = {
              Type = "oneshot";
              ExecStart = lib.escapeShellArgs [
                (lib.getExe githubTokenMinter)
                (secret "github-app/app-id")
                (secret "github-app/private-key")
                cfg.githubApp.repository
                githubTokenFile
                githubNixConfigFile
                (builtins.toJSON githubAuthRepositories)
              ];
              TimeoutStartSec = "2min";
              # root reads the SOPS key; the token goes to root:circus-github-token 0440.
              Group = githubTokenGroup;
              RuntimeDirectory = baseNameOf githubTokenDir;
              RuntimeDirectoryMode = "0750";
              RuntimeDirectoryPreserve = "yes";
              UMask = "0227";
              NoNewPrivileges = true;
              PrivateTmp = true;
              ProtectSystem = "strict";
              ProtectHome = true;
              ReadWritePaths = [ githubTokenDir ];
            };
          };
        }
        // lib.genAttrs notifyingUnits (_: {
          wants = [ "circus-github-token.service" ];
          serviceConfig.SupplementaryGroups = [ githubTokenGroup ];
        })
      ))
    ];

    systemd.timers.circus-github-token = lib.mkIf cfg.githubApp.enable {
      description = "Refresh Circus' GitHub App installation token";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "1min";
        # Installation tokens live one hour.
        OnUnitActiveSec = "45min";
        RandomizedDelaySec = "1min";
      };
    };

    users.groups = {
      ${githubTokenGroup} = lib.mkIf cfg.githubApp.enable { };
      # Owned by profiles/base/nix/secrets.nix; declared here too so the
      # evaluator's membership does not depend on which lands first.
      nix-access-tokens = { };
    };
  };
}
