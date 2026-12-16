{ config, ... }:
{
  imports = [
    ../../modules/disko/openstack-luks-btrfs.nix
    ../../profiles/specializations/rofl-build-node
    ../../services/autoupgrade-reboot.nix
    ../../services/luks-ssh-unlock/push-client.nix
    ../../services/circus
    ../../services/circus/projects.nix

    ./prompt.nix
  ];

  hardware.disko.openstack.rootDiskId =
    (builtins.fromJSON (builtins.readFile ./tf-vars.json)).disks.root.id;

  sops.secrets."circus/pr-author-ids" = config.sops.mkHostSecret {
    owner = "circus";
    restartUnits = [ "circus-queue-runner.service" ];
  };

  # Circus CI (services/circus/README.md).
  services.circus = {
    # Agents reach the queue-runner on rofl-15.
    agent.runnerHost = "rofl-15";
    # Agents upload outputs straight to niks3's bucket (under circus/), so
    # ISO-sized NARs no longer stream through the queue-runner first.
    s3Upload.enable = true;
    # GitHub as the App circus-pschmitt: commit statuses (circus/<job>) and
    # the push/pull-request webhook.
    githubApp.enable = true;
    githubStatuses.enable = true;
    githubWebhook.enable = true;
    # Ephemeral agents on rworkers (rworker-circus image), scaled by the
    # autoscaler on rofl-10 (private services/rworker-circus-pool.nix).
    rworkerPool.enable = true;
    priorityNudger.enable = true;
    qemuOverflow.enable = true;
    # Ephemeral ARM and KVM agents dispatched by Circus Extras.
    githubActionsAgents = {
      enable = true;
      kvm.enable = true;
      pullRequestAuthorIdsFile = config.sops.secrets."circus/pr-author-ids".path;
    };
    # Publish effects (ISOs, worker images, phone closures) after a green assets evaluation.
    effects = {
      enable = true;
      jobset = "assets";
      dryRun = false;
    };
  };

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "26.11";
}
