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
    adbhub = {
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers;
    };
    alles = {
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers // kvmWorkers;
    };
    anika-blue = {
      consumerBuild.enable = true;
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers // kvmWorkers;
    };
    augh.jobsets.x86_64 = checks;
    browser-daemon = {
      consumerBuild.enable = true;
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers;
    };
    bruvtab = {
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers;
    };
    bunq-sh.jobsets.x86_64 = packages;
    circus-extras.jobsets.x86_64 = packages;
    codex-ha-bridge.jobsets.x86_64 = packages;
    console = {
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers;
    };
    declaroid = {
      jobsets.x86_64 = hydra;
      artifactBridge = {
        enable = true;
        jobsets = [ "x86_64" ];
      };
    };
    docker-compose-bulk.jobsets.x86_64 = packages;
    Gadgetbridge.jobsets.x86_64 = job "master" "devShells.x86_64-linux";
    fuffies = {
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers;
    };
    homeassistant-ais-vessel-tracker.jobsets.x86_64 = packages;
    homeassistant-audiobookshelf.jobsets.x86_64 = packages;
    homeassistant-bunq.jobsets.x86_64 = packages;
    homeassistant-claude-usage.jobsets.x86_64 = job "master" "packages.x86_64-linux";
    homeassistant-coinbase-wallet.jobsets.x86_64 = packages;
    homeassistant-counterparty-logos.jobsets.x86_64 = packages;
    homeassistant-delonghi-dedica.jobsets.x86_64 = packages;
    homeassistant-enablebanking.jobsets.x86_64 = packages;
    homeassistant-endurain.jobsets.x86_64 = packages;
    homeassistant-fuffies.jobsets.x86_64 = packages;
    homeassistant-fints.jobsets.x86_64 = packages;
    homeassistant-github-copilot-usage.jobsets.x86_64 = packages;
    homeassistant-google-antigravity-usage.jobsets.x86_64 = packages;
    homeassistant-hrworks.jobsets.x86_64 = packages;
    homeassistant-kindle-opendisplay.jobsets.x86_64 = hydra;
    homeassistant-media-player-template = {
      repository = "pschmitt/media_player.template";
      jobsets.x86_64 = job "master" "packages.x86_64-linux";
    };
    homeassistant-minthouz-fano-ir.jobsets.x86_64 = packages;
    homeassistant-mmonit.jobsets.x86_64 = packages;
    homeassistant-monero-pool.jobsets.x86_64 = packages;
    homeassistant-msteams.jobsets.x86_64 = packages;
    homeassistant-netbox-asset-tag.jobsets.x86_64 = packages;
    homeassistant-netgear-m6.jobsets.x86_64 = packages;
    homeassistant-obs-studio.jobsets.x86_64 = packages;
    homeassistant-offline-devices.jobsets.x86_64 = packages;
    homeassistant-openwrt-ubus.jobsets.x86_64 = packages;
    homeassistant-pikvm.jobsets.x86_64 = packages;
    homeassistant-samsung-soundbar-local.jobsets.x86_64 = packages;
    homeassistant-shelly-advanced.jobsets.x86_64 = packages;
    homeassistant-sleep-tracking.jobsets.x86_64 = packages;
    homeassistant-smart-bulb-relay.jobsets.x86_64 = packages;
    homeassistant-speedbox.jobsets.x86_64 = packages;
    homeassistant-ssh-host.jobsets.x86_64 = packages;
    homeassistant-stove-vision.jobsets.x86_64 = packages;
    homeassistant-tesmart-kvm.jobsets.x86_64 = packages;
    homeassistant-traderepublic.jobsets.x86_64 = packages;
    homeassistant-what-should-i-wear.jobsets.x86_64 = packages;
    homeassistant-window-advisor.jobsets.x86_64 = packages;
    homeassistant-xmr-wallet-rpc.jobsets.x86_64 = packages;
    jcalapi.jobsets.x86_64 = packages;
    jellysync = {
      consumerBuild.enable = true;
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers;
    };
    jollyfin.jobsets.x86_64 = checks;
    ldifj.jobsets.x86_64 = packages;
    luks-mount-sh = {
      repository = "pschmitt/luks-mount.sh";
      jobsets.x86_64 = packages;
    };
    luks-ssh-unlock = {
      consumerBuild.enable = true;
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers // kvmWorkers;
    };
    mesh-dns = {
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers;
    };
    maoline = {
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers;
    };
    monarch = {
      consumerBuild.enable = true;
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers // kvmWorkers;
      artifactBridge = {
        enable = true;
        jobsets = [
          "x86_64"
          "aarch64"
        ];
      };
    };
    myl.jobsets.x86_64 = packages;
    myl-discovery.jobsets.x86_64 = packages;
    nbx.jobsets.x86_64 = packages;
    nixos-config = {
      jobsets =
        let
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
          # A newer push cancels older builds, so with frequent pushes the slow
          # native ARM phone systems never finished: android never cancels its
          # builds. Not an interval jobset: Circus builds those with --rebuild (a
          # reproducibility check), which fails on fresh GitHub runners.
          android = aarch64 "circusAndroidJobs" // {
            onlyBuildLatest = false;
          };
          aarch64-pkgs = aarch64 "circusAarch64Jobs";
        };
      workers = armWorkers // kvmWorkers;
    };
    noctalia-plugins.jobsets.x86_64 = hydra;
    nyetbox.jobsets.x86_64 = checks;
    obs-cli.jobsets.x86_64 = packages;
    poor-tools.jobsets.x86_64 = packages;
    postamt.jobsets.x86_64 = hydra;
    printlabel.jobsets.x86_64 = packages;
    pschmitt-dev = {
      repository = "pschmitt/pschmitt.dev";
      jobsets.x86_64 = packages;
    };
    pywax.jobsets.x86_64 = packages;
    rbw = {
      consumerBuild.enable = true;
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers;
    };
    roombapy.jobsets.x86_64 = job "main" "devShells.x86_64-linux";
    ruamel-fmt.jobsets.x86_64 = packages;
    rworker = {
      consumerBuild.enable = true;
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      # checks.server-module-vm needs KVM, which only the native workers have.
      workers = armWorkers // kvmWorkers;
    };
    sendmyl.jobsets.x86_64 = packages;
    shelly-ble-rpc.jobsets.x86_64 = packages;
    slack-react.jobsets.x86_64 = packages;
    stricknani = {
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers // kvmWorkers;
      artifactBridge = {
        enable = true;
        jobsets = [
          "x86_64"
          "aarch64"
        ];
        publishPullRequests = true;
        pullRequestChecks = "build-and-e2e";
      };
    };
    syncwich.jobsets.x86_64 = checks;
    tagesschau = {
      consumerBuild.enable = true;
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers;
    };
    tdc.jobsets.x86_64 = packages;
    teams-live = {
      consumerBuild.enable = true;
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers;
    };
    termuxpp = {
      consumerBuild.enable = true;
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers;
    };
    tmux-agentbar = {
      consumerBuild.enable = true;
      jobsets = {
        x86_64 = hydra;
        aarch64 = arm;
      };
      workers = armWorkers;
    };
    tmux-slay.jobsets.x86_64 = packages;
    tsvtool.jobsets.x86_64 = packages;
    vodafone-station-cli.jobsets.x86_64 = packages;
  };
}
