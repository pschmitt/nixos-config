{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.circus;
  repositories = lib.unique (
    map (project: project.repository) (
      lib.filter (project: project.consumerBuild.enable) (lib.attrValues cfg.projects)
    )
  );
  githubTokenUnit = "circus-github-token.service";
  scheduler = lib.getExe' config.services.circus-extras.package "circus-consumer-builds";
in
{
  config = lib.mkIf (cfg.enable && repositories != [ ]) {
    assertions = [
      {
        assertion = cfg.githubApp.enable;
        message = "Consumer-pinned builds require a GitHub App installation token.";
      }
      {
        # The publish workflow (.github/workflows/circus-consumer-publish.yml) only builds
        # producers listed in repositories.json; keep that allow list in step with the
        # projects that enable consumerBuild.
        assertion =
          lib.sort lib.lessThan (lib.importJSON ./repositories.json) == lib.sort lib.lessThan repositories;
        message = "services/circus/consumer-builds/repositories.json must list exactly the projects with consumerBuild.enable: ${builtins.toJSON (lib.sort lib.lessThan repositories)}";
      }
    ];
    systemd.services.circus-consumer-builds = {
      description = "Schedule native ARM packages for consumer flake pins";
      after = [
        "network-online.target"
        githubTokenUnit
      ];
      wants = [
        "network-online.target"
        githubTokenUnit
      ];
      path = [
        config.nix.package
        pkgs.gitMinimal
      ];
      environment.XDG_CACHE_HOME = "/var/cache/circus-consumer-builds";
      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        CacheDirectory = "circus-consumer-builds";
        StateDirectory = "circus-consumer-builds";
        LoadCredential = [ "github:${cfg.githubApp.tokenFile}" ];
        ExecStart = lib.escapeShellArgs (
          [
            scheduler
            "--consumer"
            cfg.githubApp.repository
            "--state-dir"
            "/var/lib/circus-consumer-builds"
            "--github-token-file"
            "%d/github"
          ]
          ++ lib.concatMap (repository: [
            "--repository"
            repository
          ]) repositories
        );
      };
    };

    systemd.timers.circus-consumer-builds = {
      description = "Check producer revisions and consumer pins for Circus";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "1min";
        OnUnitInactiveSec = "5min";
      };
    };
  };
}
