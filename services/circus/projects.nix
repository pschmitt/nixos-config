let
  job = branch: expression: {
    inherit branch expression;
    systems = [ "x86_64-linux" ];
  };
  packages = job "main" "packages.x86_64-linux";
  hydra = job "main" "hydraJobs.x86_64-linux";
  checks = job "main" "checks.x86_64-linux";
  arm = {
    branch = "main";
    expression = "hydraJobs.aarch64-linux";
    systems = [ "aarch64-linux" ];
  };
  armWorkers = {
    nativeArm = true;
    qemuArm = true;
    armPullRequests = true;
  };
  kvmWorkers = {
    nativeKvm = true;
    kvmPullRequests = true;
  };
in
{
  services.circus.projects = {
    alles = {
      jobsets = {
        main = hydra;
        main-arm = arm;
      };
      workers = armWorkers // kvmWorkers;
    };
    anika-blue = {
      consumerBuild.enable = true;
      jobsets = {
        main = hydra;
        main-arm = arm;
      };
      workers = armWorkers // kvmWorkers;
    };
    augh.jobsets.main = checks;
    browser-daemon = {
      consumerBuild.enable = true;
      jobsets = {
        main = hydra;
        main-arm = arm;
      };
      workers = armWorkers;
    };
    bruvtab = {
      jobsets = {
        main = hydra;
        main-arm = arm;
      };
      workers = armWorkers;
    };
    bunq-sh.jobsets.main = packages;
    circus-extras.jobsets.main = packages;
    codex-ha-bridge.jobsets.main = packages;
    console = {
      jobsets = {
        main = hydra;
        main-arm = arm;
      };
      workers = armWorkers;
    };
    declaroid = {
      jobsets.main = hydra;
      artifactBridge = {
        enable = true;
        jobsets = [ "main" ];
      };
    };
    docker-compose-bulk.jobsets.main = packages;
    Gadgetbridge.jobsets.master = job "master" "devShells.x86_64-linux";
    homeassistant-hrworks.jobsets.main = packages;
    jcalapi.jobsets.main = packages;
    jellysync = {
      consumerBuild.enable = true;
      jobsets = {
        main = hydra;
        main-arm = arm;
      };
      workers = armWorkers;
    };
    jollyfin.jobsets.main = checks;
    ldifj.jobsets.main = packages;
    luks-mount-sh = {
      repository = "pschmitt/luks-mount.sh";
      jobsets.main = packages;
    };
    luks-ssh-unlock = {
      consumerBuild.enable = true;
      jobsets = {
        main = hydra;
        main-arm = arm;
      };
      workers = armWorkers // kvmWorkers;
    };
    monarch = {
      consumerBuild.enable = true;
      jobsets = {
        main = hydra;
        main-arm = arm;
      };
      workers = armWorkers // kvmWorkers;
      artifactBridge = {
        enable = true;
        jobsets = [
          "main"
          "main-arm"
        ];
      };
    };
    myl.jobsets.main = packages;
    myl-discovery.jobsets.main = packages;
    nbx.jobsets.main = packages;
    nixos-config = {
      jobsets =
        let
          # homelab cancels an older push's builds, so with frequent pushes the
          # slow native ARM builds (the phone systems, their packages) never
          # finished. The aarch64 jobsets never cancel their builds. Not interval
          # jobsets: Circus builds those with --rebuild (a reproducibility check),
          # which fails on fresh GitHub runners.
          aarch64 = expression: {
            inherit expression;
            # The expression only has aarch64 packages; the systems are what their
            # dependencies may be built for. Circus drops dependencies of a system
            # not listed here, so an x86_64 cross-compiler output of an aarch64
            # package would land on an ARM builder and fail (platform mismatch).
            # Listed explicitly: Circus keeps a jobset's stored systems when unset.
            systems = [
              "aarch64-linux"
              "x86_64-linux"
            ];
            onlyBuildLatest = false;
          };
        in
        {
          # circusJobs split up (flake.nix) so that no evaluation nears the
          # evaluator's memory limit: home servers and Pis with the checks and
          # x86_64 packages; ge2, gk4, x13; the cloud VMs; installer ISOs,
          # OpenStack worker images and the sensor VM; the phones' packages; the
          # other aarch64 packages.
          homelab.expression = "circusHomelabJobs";
          workstations.expression = "circusWorkstationsJobs";
          cloud.expression = "circusCloudJobs";
          assets.expression = "circusAssetsJobs";
          android = aarch64 "circusAndroidJobs";
          aarch64-pkgs = aarch64 "circusAarch64Jobs";
        };
      workers = armWorkers // kvmWorkers;
    };
    noctalia-plugins.jobsets.main = hydra;
    nyetbox.jobsets.main = checks;
    obs-cli.jobsets.main = packages;
    poor-tools.jobsets.main = packages;
    printlabel.jobsets.main = packages;
    pschmitt-dev = {
      repository = "pschmitt/pschmitt.dev";
      jobsets.main = packages;
    };
    pywax.jobsets.main = packages;
    rbw = {
      consumerBuild.enable = true;
      jobsets = {
        main = hydra;
        main-arm = arm;
      };
      workers = armWorkers;
    };
    roombapy.jobsets.main = job "main" "devShells.x86_64-linux";
    ruamel-fmt.jobsets.main = packages;
    rworker = {
      consumerBuild.enable = true;
      jobsets = {
        main = hydra;
        main-arm = arm;
      };
      workers = armWorkers;
    };
    sendmyl.jobsets.main = packages;
    shelly-ble-rpc.jobsets.main = packages;
    slack-react.jobsets.main = packages;
    stricknani = {
      jobsets = {
        main = hydra;
        main-arm = arm;
      };
      workers = armWorkers // kvmWorkers;
      artifactBridge = {
        enable = true;
        jobsets = [
          "main"
          "main-arm"
        ];
        publishPullRequests = true;
        pullRequestChecks = "build-and-e2e";
      };
    };
    syncwich.jobsets.main = checks;
    tagesschau = {
      consumerBuild.enable = true;
      jobsets = {
        main = hydra;
        main-arm = arm;
      };
      workers = armWorkers;
    };
    tdc.jobsets.main = packages;
    teams-live = {
      consumerBuild.enable = true;
      jobsets = {
        main = hydra;
        main-arm = arm;
      };
      workers = armWorkers;
    };
    termuxpp = {
      consumerBuild.enable = true;
      jobsets = {
        main = hydra;
        main-arm = arm;
      };
      workers = armWorkers;
    };
    tmux-slay.jobsets.main = packages;
    tsvtool.jobsets.main = packages;
    vodafone-station-cli.jobsets.main = packages;
  };
}
