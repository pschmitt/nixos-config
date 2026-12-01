{ publicHost }:
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.circus;
  secret = name: config.sops.secrets."circus/${name}".path;
  # The minter rotates this token in place. Extras reads it at request time.
  githubTokenDir = "/run/circus-github-token";
  inherit (cfg.githubApp) tokenFile tokenGroup;
  githubAuthRepositories = map (project: project.repository) (
    lib.filter (project: project.privateGit) (lib.attrValues cfg.projects)
  );
  # Nix's canonical GitHub tarball fetch needs a token for private project
  # sources; the minter writes a path-scoped extra-access-tokens config here.
  githubNixConfigFile = "${githubTokenDir}/nix-extra.conf";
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
  # Start the token minter before the evaluator and queue runner.
  notifyingUnits = [
    "circus-evaluator"
    "circus-queue-runner"
  ];

  # The host's nix.conf snippet with the git.wiit.one token (private config,
  # root-only like nixbot's): the evaluator fetches GitLab flake inputs with
  # it. Agents only realise derivations through the root nix-daemon, which
  # already includes it.
  gitlabNixConf = config.sops.templates.nix-access-token-gitlab.path or null;

in
{
  options.services.circus = {
    githubStatuses.enable = lib.mkEnableOption ''
      commit statuses (context circus/<job>) on GitHub, using the GitHub App
      token (githubApp) or else the token in the host secret
      circus/github-status-token
    '';

    githubApp = {
      tokenFile = lib.mkOption {
        type = lib.types.str;
        default = "${githubTokenDir}/token";
        readOnly = true;
        internal = true;
      };
      tokenGroup = lib.mkOption {
        type = lib.types.str;
        default = "circus-github-token";
        readOnly = true;
        internal = true;
      };

      enable = lib.mkEnableOption ''
        authenticating to GitHub as a GitHub App: a timer mints installation
        tokens from the host secrets circus/github-app/app-id and
        circus/github-app/private-key
      '';
      commentAuthor = lib.mkOption {
        type = lib.types.str;
        description = "GitHub login that owns the existing Circus PR summary comments.";
      };

      repository = lib.mkOption {
        type = lib.types.str;
        description = "owner/repo whose App installation the tokens are minted for.";
      };
    };

    githubWebhook.enable = lib.mkEnableOption ''
      the GitHub webhook endpoint (pull-request evaluations), signed with the
      host secret circus/github-webhook-secret
    '';

  };
  config = {
    sops.secrets =
      { }
      // lib.optionalAttrs cfg.githubWebhook.enable {
        "circus/github-webhook-secret" = config.sops.mkHostSecret { };
      }
      // lib.optionalAttrs (cfg.githubStatuses.enable && !cfg.githubApp.enable) {
        # Fine-grained token with commit status write access.
        "circus/github-status-token" = config.sops.mkHostSecret { };
      }
      // lib.optionalAttrs cfg.githubApp.enable {
        # App ID and private key (PEM).
        "circus/github-app/app-id" = config.sops.mkHostSecret { };
        "circus/github-app/private-key" = config.sops.mkHostSecret { };
      };
    services = {
      circus.settings = {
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
      };
      circus-extras = {
        githubWebhook = lib.mkIf cfg.githubWebhook.enable {
          enable = true;
          secretFile = secret "github-webhook-secret";
          approvalAuthorFile = cfg.githubActionsAgents.pullRequestAuthorIdsFile;
        };
        githubComments =
          lib.mkIf (cfg.githubWebhook.enable && cfg.githubApp.enable && cfg.githubStatuses.enable)
            {
              enable = true;
              inherit tokenFile;
              publicUrl = "https://${publicHost}";
              # Link PR comments to the Circus Extras dashboard where it runs.
              dashboardUrl =
                if config.services.circus-extras.enable then "https://build.${config.domains.main}" else null;
              author = cfg.githubApp.commentAuthor;
            };
        githubStatuses = lib.mkIf (cfg.githubStatuses.enable && cfg.githubApp.enable) {
          enable = true;
          inherit tokenFile;
          inherit tokenGroup;
          # The circus/jobset/* statuses link to the evaluation on the dashboard.
          dashboardUrl =
            if config.services.circus-extras.enable then "https://build.${config.domains.main}" else null;
        };
      };
      monit.checks = {
        circus-github-token = lib.mkIf cfg.githubApp.enable {
          type = "file";
          path = tokenFile;
          group = "services";
          restartUnit = "circus-github-token";
          conditions = ''
            if timestamp > 70 minutes then restart
            if 3 restarts within 10 cycles then alert
          '';
        };
      };
    };
    systemd.services = lib.mkMerge [
      {
        circus-evaluator = {
          environment =
            lib.optionalAttrs (cfg.githubApp.enable && githubAuthRepositories != [ ]) {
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
          serviceConfig.LoadCredential = lib.optional (gitlabNixConf != null) "nix-gitlab:${gitlabNixConf}";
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
                tokenFile
                githubNixConfigFile
                (builtins.toJSON githubAuthRepositories)
              ];
              TimeoutStartSec = "2min";
              # root reads the SOPS key; the token goes to root:circus-github-token 0440.
              Group = tokenGroup;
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
          serviceConfig.SupplementaryGroups = [ tokenGroup ];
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

    users.groups.${tokenGroup} = lib.mkIf cfg.githubApp.enable { };
  };
}
