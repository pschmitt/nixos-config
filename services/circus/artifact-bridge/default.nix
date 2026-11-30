{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  circus = config.services.circus;
  projects = lib.filterAttrs (_: project: project.artifactBridge.enable) circus.projects;
  names = lib.attrNames projects;
  prNames = lib.attrNames (
    lib.filterAttrs (_: project: project.artifactBridge.publishPullRequests) projects
  );
  secret = name: config.sops.secrets."circus/${name}".path;
  niks3 =
    inputs.nixos-config-private.inputs.niks3.packages.${pkgs.stdenv.hostPlatform.system}.default;
  bridge = lib.getExe' config.services.circus-extras.package "circus-artifact-bridge";
in
{
  config = lib.mkIf (names != [ ]) {
    # The daemon performs substitutions for the unprivileged publisher.
    # An output may appear in Circus after an earlier lookup missed it.
    nix.settings.narinfo-cache-negative-ttl = 0;

    assertions = [
      {
        assertion =
          circus.enable && circus.effects.enable && circus.githubApp.enable && circus.rworkerPool.enable;
        message = "The artifact bridge requires Circus, its effects, GitHub App, and read-only API key.";
      }
      {
        assertion = prNames == [ ] || circus.githubActionsAgents.pullRequestAuthorIdsFile != null;
        message = "Circus PR artifact publishing requires the trusted PR author list.";
      }
    ]
    ++ lib.mapAttrsToList (name: project: {
      assertion =
        builtins.match "[A-Za-z0-9_-]+" name != null
        && project.artifactBridge.jobsets != [ ]
        && lib.all (
          job: builtins.hasAttr job project.jobsets && project.jobsets.${job}.branch == "main"
        ) project.artifactBridge.jobsets
        && (
          project.artifactBridge.pullRequestChecks == "none" || project.artifactBridge.publishPullRequests
        );
      message = "Circus artifact bridge ${name} requires a service-safe name, main-branch jobsets, and PR publishing if PR checks are configured.";
    }) projects;

    sops.secrets."circus/effects-secrets".restartUnits = lib.mkAfter (
      map (name: "circus-${name}-artifact-bridge.service") names
    );
    sops.secrets."circus/pr-author-ids".restartUnits = lib.mkIf (prNames != [ ]) (
      lib.mkAfter (map (name: "circus-${name}-artifact-bridge.service") prNames)
    );

    users.users = lib.genAttrs (map (name: "circus-${name}-bridge") names) (name: {
      isSystemUser = true;
      group = name;
    });
    users.groups = lib.genAttrs (map (name: "circus-${name}-bridge") names) (_: { });

    systemd.services = lib.mapAttrs' (
      name: project:
      lib.nameValuePair "circus-${name}-artifact-bridge" {
        description = "Publish ${name} Circus artifacts to Niks3";
        wantedBy = [ "multi-user.target" ];
        after = [
          "network-online.target"
          "circus-server.service"
        ];
        wants = [ "network-online.target" ];
        environment = lib.optionalAttrs project.privateGit {
          inherit (config.systemd.services.circus-evaluator.environment)
            GIT_CONFIG_GLOBAL
            GIT_TERMINAL_PROMPT
            ;
        };
        path = [
          config.nix.package
          niks3
          pkgs.gitMinimal
        ];
        serviceConfig = {
          User = "circus-${name}-bridge";
          Group = "circus-${name}-bridge";
          SupplementaryGroups = [ "circus-github-token" ];
          StateDirectory = "circus-${name}-bridge";
          StateDirectoryMode = "0700";
          RuntimeDirectory = "circus-${name}-bridge";
          RuntimeDirectoryMode = "0700";
          UMask = "0077";
          LoadCredential = [
            "api:${secret "autoscaler-api-key"}"
            "secrets:${secret "effects-secrets"}"
          ]
          ++ lib.optional (builtins.elem name prNames) "pr-authors:${toString circus.githubActionsAgents.pullRequestAuthorIdsFile}";
          ExecStart = lib.escapeShellArgs (
            [
              bridge
              "--repository"
              project.repository
              "--project"
              name
              "--api"
              "http://127.0.0.1:${toString circus.settings.server.port}"
              "--api-token-file"
              "%d/api"
              "--github-token-file"
              "/run/circus-github-token/token"
              "--secrets-file"
              "%d/secrets"
              "--state-dir"
              "/var/lib/circus-${name}-bridge"
              "--runtime-dir"
              "/run/circus-${name}-bridge"
            ]
            ++ lib.concatMap (jobset: [
              "--jobset"
              jobset
            ]) project.artifactBridge.jobsets
            ++ lib.optionals project.artifactBridge.publishPullRequests [
              "--publish-prs"
              "--pr-author-ids-file"
              "%d/pr-authors"
              "--pr-checks"
              project.artifactBridge.pullRequestChecks
            ]
          );
          Restart = "always";
          RestartSec = 10;
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          RestrictAddressFamilies = [
            "AF_UNIX"
            "AF_INET"
            "AF_INET6"
          ];
        };
      }
    ) projects;
  };
}
