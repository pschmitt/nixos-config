{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.circus;
  githubTokenUnit = "circus-github-token.service";
  scheduler = lib.getExe' config.services.circus-extras.package "circus-consumer-builds";
in
{
  options.services.circus.consumerBuildRepositories = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = "Trusted GitHub repositories whose packages are built against the consumer's flake inputs.";
  };

  config = lib.mkIf (cfg.enable && cfg.consumerBuildRepositories != [ ]) {
    assertions = [
      {
        assertion = cfg.githubApp.enable;
        message = "Consumer-pinned builds require a GitHub App installation token.";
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
        LoadCredential = [ "github:/run/circus-github-token/token" ];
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
          ]) cfg.consumerBuildRepositories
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
