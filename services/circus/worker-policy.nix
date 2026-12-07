{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.circus;
  policyConsumers = [
    "circus-evaluator.service"
    "circus-queue-runner.service"
  ]
  ++ lib.optional (
    cfg.githubWebhook.enable && cfg.githubActionsAgents.pullRequestAuthorIdsFile != null
  ) "circus-extras-github-webhook.service";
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
in
{
  config = lib.mkIf cfg.githubActionsAgents.enable {
    services.postgresql.ensureUsers = [
      { name = "circus-extras-github-webhook"; }
    ]
    ++ lib.optional (config.services.circus-extras.forceDatabase != null) { name = "circus-extras"; };
    # "Build anyway" on the dashboard: users who may bump can release an
    # unapproved pull request's held ARM and KVM builds, for one commit.
    services.circus-extras.forceDatabase = lib.mkIf (
      config.services.circus-extras.enable && config.services.circus-extras.bumpKeyFile != null
    ) "circus";
    systemd.services = {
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
          # The SQL policy; a reload re-applies just this.
          policy = map lib.escapeShellArgs [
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
          ];
          # Backfills PR approvals at start. It reads a credential that only
          # exists while the unit starts, and the webhook approves new PRs.
          seed = lib.escapeShellArgs (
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
          );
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
          before = policyConsumers;
          requiredBy = policyConsumers;
          # The queue runner requires this unit, so restarting it would restart
          # the queue runner too and put every running build back in the queue.
          # A changed policy (every circus-extras update) is applied by a reload.
          reloadIfChanged = true;
          reloadTriggers = [ poolPolicyFile ];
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
            ExecStart = policy ++ [ seed ];
            ExecReload = policy;
          };
        };

    };
  };
}
