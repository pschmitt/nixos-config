# Local LLM inference guest for the EDGE sites: vLLM in podman on NVIDIA GPUs,
# the weights fetched through the site's egress proxy onto a data volume, a
# reverse SSH tunnel that publishes the API (and Monit) on a receiver host,
# and a Monit that Monarch pulls through that tunnel.
#
# Site topology (egress proxy, gateway quirks, receiver) is not part of this
# module: the host sets the options below from the private repository.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.edgeInference;
  inherit (lib) mkOption types;

  stateDir = "/var/lib/edge-inference";
  etcDir = "/etc/edge-inference";

  hf = pkgs.python3.withPackages (ps: [
    ps.huggingface-hub
    ps.hf-xet
  ]);

  gpuStats = pkgs.writeShellApplication {
    name = "gpu-stats";
    runtimeInputs = [
      pkgs.gawk
      config.hardware.nvidia.package.bin
    ];
    text = builtins.readFile ./edge-inference/gpu-stats.sh;
  };

  systemctl = lib.getExe' pkgs.systemd "systemctl";

  unitCheck = unit: {
    type = "program";
    path = "${systemctl} is-active --quiet ${unit}.service";
    group = "edge-inference";
    startProgram = "${systemctl} start ${unit}.service";
    stopProgram = "${systemctl} stop ${unit}.service";
    restartUnit = "${unit}.service";
    conditions = "if status != 0 for 3 cycles then alert";
  };

  vllmImage = {
    imageName = "docker.io/vllm/vllm-openai";
    imageDigest = "sha256:626d4b152473e627bf5e90e91e4e37a654e9e3701c27926e89acec55a6cc3c56";
    hash = "sha256-Fu59tNlqN2jsue1RWcdehN+YEgh2oxKtjmSJnhxuAoc=";
    finalImageName = "docker.io/vllm/vllm-openai";
    # renovate: datasource=docker depName=docker.io/vllm/vllm-openai
    finalImageTag = "v0.35.0";
  };
in
{
  options.services.edgeInference = {
    enable = lib.mkEnableOption "the local coding inference stack";

    bakeVllmImage = lib.mkEnableOption ''
      shipping the vLLM container image inside the system closure instead of
      pulling it from the registry through the egress proxy
    '';

    model = {
      name = mkOption {
        type = types.str;
        default = "Qwen/Qwen3.8-27B";
        description = "Hugging Face repository of the served model.";
      };
      revision = mkOption {
        type = types.str;
        default = "37561816e66b5b9153b1b64c10968c18c1e6f4a0";
        description = "Pinned revision of the model repository.";
      };
    };

    tensorParallelSize = mkOption {
      type = types.ints.positive;
      default = 2;
      description = "Number of GPUs the model is sharded over.";
    };

    dtype = mkOption {
      type = types.str;
      default = "bfloat16";
      description = "Activation data type passed to vLLM as --dtype.";
    };

    maxModelLen = mkOption {
      type = types.ints.positive;
      default = 131072;
      description = ''
        Context window passed as --max-model-len. OpenCode's system prompt and
        tool definitions alone exceed 32K. The model's native window is 262K,
        but the KV cache has to hold it: size it to the GPU memory left after
        the weights.
      '';
    };

    speculativeConfig = mkOption {
      type = types.nullOr (types.attrsOf types.anything);
      default = {
        method = "mtp";
        num_speculative_tokens = 2;
      };
      description = ''
        Speculative decoding configuration, passed as JSON to
        --speculative-config; null disables it. The default uses the
        checkpoint's MTP head (on the dual A100 host one stream went from 39
        to 91 tok/s, acceptance ~2.8 of 3). Do not raise
        --max-num-batched-tokens to 16384: the extra activation memory leaves
        too little KV cache for 128K.
      '';
    };

    extraArgs = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [
        "--gpu-memory-utilization"
        "0.93"
      ];
      description = "Further vLLM arguments, appended to the command line.";
    };

    mmonitHost = mkOption {
      type = types.nullOr types.str;
      default = "mmonit.${config.domains.main}";
      description = ''
        M/Monit host the guest's Monit reports to. Monit cannot use the egress
        proxy, so the tunnel forwards the guest's 127.0.0.1:443 to this host's
        port 443 through the receiver, and the name resolves to 127.0.0.1 here
        (TLS and SNI stay intact). The receiver must permit opening it. Null
        reports to Monarch only (by pull).
      '';
    };
    egressProxy = mkOption {
      type = types.str;
      example = "proxy.example:3128";
      description = ''
        host:port of the HTTP proxy that carries HTTPS for nix, podman and
        Hugging Face, and CONNECT to the tunnel receiver. The site's shared
        network has no direct egress.
      '';
    };

    tunnel = {
      apiPort = mkOption {
        type = types.port;
        default = 18000;
        description = ''
          Port on the receiver's loopback that the tunnel forwards to the local
          vLLM API. Every guest needs its own port on a shared receiver.
        '';
      };
      monitPort = mkOption {
        type = types.port;
        default = 18812;
        description = ''
          Port on the receiver's loopback that the tunnel forwards to this
          guest's Monit.
        '';
      };
      destination = mkOption {
        type = types.str;
        example = "edge-inference@receiver.example";
        description = ''
          user@host of the tunnel receiver (written to tunnel.env). Only used
          with `runtimeFiles.declarative`.
        '';
      };
      knownHosts = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = ''
          known_hosts lines pinning the receiver's host key. Only used with
          `runtimeFiles.declarative`.
        '';
      };
    };

    runtimeFiles.declarative = lib.mkEnableOption ''
      rendering the runtime files under /etc/edge-inference from sops-nix
      (`edge-inference/vllm-api-key`, `edge-inference/tunnel-key` and
      `edge-inference/monit-password` in the host's SOPS file) and the options
      above, instead of staging them by hand
    '';

    gatewayNeighbor = mkOption {
      type = types.nullOr (
        types.submodule {
          options = {
            address = mkOption {
              type = types.str;
              description = "Gateway address.";
            };
            mac = mkOption {
              type = types.str;
              description = "Physical (VRRP) MAC address of the gateway.";
            };
          };
        }
      );
      default = null;
      description = ''
        Pin the gateway to its physical MAC. A DVR router can answer ARP for
        the gateway on the guest's hypervisor, but its centralized SNAT is
        unreachable across the site's hub-and-spoke L2.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    networking = {
      useNetworkd = true;
      proxy = {
        default = "http://${cfg.egressProxy}";
        noProxy = "127.0.0.1,localhost";
      };
      # Reached through the tunnel's forward (mmonitHost).
      hosts = lib.mkIf (cfg.mmonitHost != null) { "127.0.0.1" = [ cfg.mmonitHost ]; };
    };

    nixpkgs.config.allowUnfree = true;
    services.xserver.videoDrivers = [ "nvidia" ];
    hardware = {
      nvidia = {
        open = true;
        modesetting.enable = true;
      };
      nvidia-container-toolkit.enable = true;
    };

    virtualisation = {
      podman.enable = true;
      # One stream through the egress proxy reaches about 4 MB/s and stalls
      # when its ktunnel reconnects; parallel layer copies reach about 30 MB/s.
      containers.containersConf.settings.engine.image_parallel_copies = 6;
      oci-containers = {
        backend = "podman";
        containers.edge-inference = {
          ports = [ "127.0.0.1:8000:8000" ];
          volumes = [ "${stateDir}:/root/.cache/huggingface" ];
          environment = config.networking.proxy.envVars;
          environmentFiles = [ "${etcDir}/vllm.env" ];
          extraOptions = [
            "--device=nvidia.com/gpu=all"
            "--shm-size=8g"
          ];
          cmd = [
            cfg.model.name
            "--revision"
            cfg.model.revision
            "--served-model-name"
            (lib.toLower (baseNameOf cfg.model.name))
            "--tensor-parallel-size"
            (toString cfg.tensorParallelSize)
            "--dtype"
            cfg.dtype
            "--max-model-len"
            (toString cfg.maxModelLen)
            "--limit-mm-per-prompt"
            ''{"image":0,"video":0}''
            "--enable-auto-tool-choice"
            "--tool-call-parser"
            "qwen3_coder"
            "--reasoning-parser"
            "qwen3"
          ]
          ++ lib.optionals (cfg.speculativeConfig != null) [
            "--speculative-config"
            (builtins.toJSON cfg.speculativeConfig)
          ]
          ++ cfg.extraArgs;
        }
        // (
          if cfg.bakeVllmImage then
            {
              image = "${vllmImage.finalImageName}:${vllmImage.finalImageTag}";
              imageFile = pkgs.dockerTools.pullImage vllmImage;
              pull = "never";
            }
          else
            {
              # Pin the digest; the tag only names the stored image.
              image = "${vllmImage.imageName}@${vllmImage.imageDigest}";
            }
        );
      };
    };

    fileSystems.${stateDir} = {
      device = "/dev/disk/by-label/edge-inference";
      fsType = "ext4";
      options = [
        "nofail"
        "x-systemd.device-timeout=10s"
      ];
    };

    # Monarch pulls this Monit through the tunnel (Monit cannot report
    # through the egress proxy). The web interface stays on localhost and,
    # since tunnelled connections also arrive from localhost, only the
    # staged credentials let anyone in: no "allow localhost".
    services.monit = {
      enable = true;
      config = ''
        set daemon 30
        set log syslog
        set limits { programOutput: 8 kB }

        set httpd port 2812 and
          use address 127.0.0.1
          allow cleartext ${etcDir}/monit-htpasswd
      ''
      + lib.optionalString (cfg.mmonitHost != null) ''

        include ${config.sops.templates."edge-inference-mmonit".path}
      '';

      checks = {
        system = {
          type = "system";
          name = config.networking.hostName;
          group = "system";
          conditions = ''
            if loadavg (5min) > 16 for 5 cycles then alert
            if memory usage > 90% for 5 cycles then alert
          '';
        };
        rootfs = {
          type = "filesystem";
          path = "/";
          group = "storage";
          conditions = "if space usage > 85% then alert";
        };
        models = {
          type = "filesystem";
          path = stateDir;
          group = "storage";
          conditions = "if space usage > 90% then alert";
        };
        vllm = {
          type = "host";
          address = "127.0.0.1";
          group = "edge-inference";
          conditions = ''
            if failed port 8000 protocol http request "/health"
              with timeout 15 seconds for 3 cycles
            then alert
          '';
        };
        gpus = {
          type = "program";
          path = lib.getExe gpuStats;
          group = "edge-inference";
          conditions = ''
            if status = 1 for 3 cycles then alert
            if status = 2 then alert
          '';
        };
        podman-edge-inference = unitCheck "podman-edge-inference";
        edge-inference-tunnel = unitCheck "edge-inference-tunnel";
      };
    };

    sops = lib.mkMerge [
      (lib.mkIf cfg.runtimeFiles.declarative {
        secrets = {
          "edge-inference/vllm-api-key" = config.sops.mkHostSecret { };
          "edge-inference/tunnel-key" = config.sops.mkHostSecret {
            path = "${etcDir}/tunnel-key";
            mode = "0400";
          };
          "edge-inference/monit-password" = config.sops.mkHostSecret { };
        };
        templates = {
          "edge-inference/vllm.env" = {
            path = "${etcDir}/vllm.env";
            mode = "0400";
            content = ''
              VLLM_API_KEY=${config.sops.placeholder."edge-inference/vllm-api-key"}
            '';
          };
          "edge-inference/monit-htpasswd" = {
            path = "${etcDir}/monit-htpasswd";
            mode = "0400";
            content = ''
              monit:${config.sops.placeholder."edge-inference/monit-password"}
            '';
          };
        };
      })
      # The servers' shared `set mmonit` line (profiles/specializations/server/monit.nix).
      (lib.mkIf (cfg.mmonitHost != null) {
        secrets."monit/config/mmonit" = { };
        templates."edge-inference-mmonit" = {
          # The secret has no trailing newline; without one Monit cannot parse
          # the line that follows the include.
          content = config.sops.placeholder."monit/config/mmonit" + "\n";
          mode = "0400";
          reloadUnits = [ "monit.service" ];
        };
      })
    ];

    environment.etc = {
      "edge-inference/ssh_config".text = ''
        Host *
          BatchMode yes
          ExitOnForwardFailure yes
          ServerAliveInterval 20
          ServerAliveCountMax 3
          StrictHostKeyChecking yes
          UserKnownHostsFile ${etcDir}/known-hosts
          IdentitiesOnly yes
          ProxyCommand ${lib.getExe' pkgs.netcat-openbsd "nc"} -X connect -x ${cfg.egressProxy} %h %p
      '';
    }
    // lib.optionalAttrs cfg.runtimeFiles.declarative {
      "edge-inference/tunnel.env".text = ''
        LOCAL_CODING_TUNNEL_DESTINATION=${cfg.tunnel.destination}
      '';
      "edge-inference/known-hosts".text = lib.concatLines cfg.tunnel.knownHosts;
    };

    systemd = {
      network.networks."10-shared" = {
        # Not Type=ether: that also matches podman's veth interfaces.
        matchConfig.Name = "en*";
        networkConfig.DHCP = "ipv4";
        neighbors = lib.optional (cfg.gatewayNeighbor != null) {
          Address = cfg.gatewayNeighbor.address;
          LinkLayerAddress = cfg.gatewayNeighbor.mac;
        };
        linkConfig.RequiredForOnline = "routable";
      };

      services = {
        monit.unitConfig.ConditionPathExists = "${etcDir}/monit-htpasswd";

        # Fetch the weights separately: a stalled stream through the egress
        # proxy would otherwise hang vLLM's startup without any retry.
        edge-inference-weights = {
          description = "Download the local coding model weights";
          unitConfig = {
            ConditionPathIsMountPoint = stateDir;
            RequiresMountsFor = stateDir;
          };
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
          environment = config.networking.proxy.envVars // {
            HF_HOME = stateDir;
            HF_HUB_DOWNLOAD_TIMEOUT = "60";
            HF_XET_HIGH_PERFORMANCE = "1";
          };
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            # Resumes partial files; the timeout catches stalls the HTTP
            # timeout misses.
            ExecStart = "${lib.getExe' pkgs.coreutils "timeout"} 20m ${hf}/bin/hf download ${cfg.model.name} --revision ${cfg.model.revision} --max-workers 16";
            Restart = "on-failure";
            RestartSec = "10s";
          };
        };

        podman-edge-inference = {
          requires = [ "edge-inference-weights.service" ];
          unitConfig = {
            ConditionPathIsMountPoint = stateDir;
            ConditionPathExists = "${etcDir}/vllm.env";
            RequiresMountsFor = stateDir;
          };
          after = [
            "nvidia-container-toolkit-cdi-generator.service"
            "edge-inference-weights.service"
          ];
          environment = config.networking.proxy.envVars;
        };

        edge-inference-tunnel = {
          description = "Reverse SSH tunnel for the local coding API";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
          unitConfig.ConditionPathExists = [
            "${etcDir}/tunnel-key"
            "${etcDir}/known-hosts"
            "${etcDir}/tunnel.env"
          ];
          serviceConfig = {
            EnvironmentFile = "${etcDir}/tunnel.env";
            LoadCredential = "ssh-key:${etcDir}/tunnel-key";
            ExecStart = lib.concatStringsSep " " [
              (lib.getExe pkgs.openssh)
              "-NT"
              "-F ${etcDir}/ssh_config"
              "-i %d/ssh-key"
              "-R 127.0.0.1:${toString cfg.tunnel.apiPort}:127.0.0.1:8000"
              # Monit, pulled by Monarch through the receiver
              "-R 127.0.0.1:${toString cfg.tunnel.monitPort}:127.0.0.1:2812"
              # M/Monit, which this Monit reports to (mmonitHost)
              # on both loopbacks: the name also resolves to ::1 here, and Monit
              # does not fall back to IPv4 after a refused connection
              (lib.optionalString (
                cfg.mmonitHost != null
              ) "-L 127.0.0.1:443:${cfg.mmonitHost}:443 -L [::1]:443:${cfg.mmonitHost}:443")
              "\${LOCAL_CODING_TUNNEL_DESTINATION}"
            ];
            Restart = "always";
            RestartSec = "10s";
          };
        };
      };
    };
  };
}
