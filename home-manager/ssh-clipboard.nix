{
  config,
  lib,
  hostname ? config.home.username,
  pkgs,
  ...
}:
let
  cfg = config.services.ssh-clipboard;

  jsonFormat = pkgs.formats.json { };

  nodeIdHash = builtins.hashString "sha256" "${cfg.nodeName}:${config.home.homeDirectory}";
  generatedNodeId =
    let
      inherit (builtins) substring;
    in
    "${substring 0 8 nodeIdHash}-${substring 8 4 nodeIdHash}-4${substring 13 3 nodeIdHash}-8${substring 17 3 nodeIdHash}-${substring 20 12 nodeIdHash}";

  configFile = jsonFormat.generate "ssh-clipboard-config.json" {
    version = 1;
    node_id = if cfg.nodeId == null then generatedNodeId else cfg.nodeId;
    node_name = cfg.nodeName;
    peers = map (peer: {
      inherit (peer) name;
      ssh_command = peer.sshCommand;
    }) cfg.peers;
    max_bytes = cfg.maxBytes;
    poll_interval_ms = cfg.pollIntervalMs;
    headless_x11 = cfg.headlessX11;
  };

  headless = cfg.headlessX11 || cfg.headlessWayland;

  # sway names its socket wayland-N; a stable symlink lets sessions and the
  # daemon find it without guessing N
  waylandSocket = "wayland-ssh-clipboard";

  swayConfig = pkgs.writeText "ssh-clipboard-sway.conf" ''
    xwayland disable
    exec ${pkgs.coreutils}/bin/ln -sfn "$WAYLAND_DISPLAY" "$XDG_RUNTIME_DIR/${waylandSocket}"
  '';

  waitForSocket = pkgs.writeShellScript "ssh-clipboard-sway-wait" ''
    for _ in $(${pkgs.coreutils}/bin/seq 100)
    do
      [[ -S "$XDG_RUNTIME_DIR/${waylandSocket}" ]] && exit 0
      ${pkgs.coreutils}/bin/sleep 0.1
    done
    echo "sway did not create its Wayland socket" >&2
    exit 1
  '';

  serviceEnvironment = [
    "PATH=${
      lib.makeBinPath [
        config.home.profileDirectory
        pkgs.bash
        pkgs.bind
        pkgs.coreutils
        pkgs.gawk
        pkgs.gnugrep
        pkgs.iproute2
        pkgs.jq
        pkgs.netcat-openbsd
        pkgs.openssh
        pkgs.procps
        cfg.package
      ]
    }"
    "SSH_CLIPBOARD_DISABLE_AUTO_UPDATE=1"
  ]
  ++ lib.optional cfg.headlessX11 "DISPLAY=:99"
  ++ lib.optional cfg.headlessWayland "WAYLAND_DISPLAY=${waylandSocket}";

  serviceAfter = [
    "network-online.target"
  ]
  ++ lib.optional cfg.headlessX11 "ssh-clipboard-xvfb.service"
  ++ lib.optional cfg.headlessWayland "ssh-clipboard-sway.service"
  ++ lib.optional (!headless) "graphical-session.target";

  serviceWants = [
    "network-online.target"
  ]
  ++ lib.optional cfg.headlessX11 "ssh-clipboard-xvfb.service"
  ++ lib.optional cfg.headlessWayland "ssh-clipboard-sway.service";

  serviceWantedBy = if headless then "default.target" else "graphical-session.target";

  watchdog = pkgs.writeShellApplication {
    name = "ssh-clipboard-watchdog";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.procps
      pkgs.systemd
      pkgs.xclip
    ];
    text = builtins.readFile ./scripts/ssh-clipboard-watchdog.sh;
  };

  # Processes started without WAYLAND_DISPLAY (older shells, tmux panes,
  # non-login SSH) still find the headless compositor
  wlClipboardHeadless = pkgs.symlinkJoin {
    name = "wl-clipboard-headless";
    paths = [ pkgs.wl-clipboard ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      for bin in wl-copy wl-paste
      do
        wrapProgram "$out/bin/$bin" --set-default WAYLAND_DISPLAY ${waylandSocket}
      done
    '';
  };

  # xclip-backed stand-ins for wl-clipboard on the headless Xvfb display
  wlPasteShim = pkgs.writeShellApplication {
    name = "wl-paste";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.xclip
    ];
    text = builtins.readFile ./scripts/wl-paste.sh;
  };

  wlCopyShim = pkgs.writeShellApplication {
    name = "wl-copy";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.perl
      pkgs.xclip
    ];
    text = builtins.readFile ./scripts/wl-copy.sh;
  };
in
{
  options.services.ssh-clipboard = {
    enable = lib.mkEnableOption "native encrypted clipboard synchronization over SSH";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.ssh-clipboard;
      description = "The ssh-clipboard package to run.";
    };

    nodeId = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Stable UUID identifying this clipboard node; generated from the host identity when unset.";
    };

    nodeName = lib.mkOption {
      type = lib.types.str;
      default = hostname;
      description = "Human-readable name advertised to clipboard peers.";
    };

    peers = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            name = lib.mkOption {
              type = lib.types.str;
              description = "Name used for this peer in status output.";
            };

            sshCommand = lib.mkOption {
              type = lib.types.str;
              description = "SSH command used to reach the peer, without a remote command.";
            };
          };
        }
      );
      default = [ ];
      description = "Clipboard peers to connect to persistently over SSH.";
    };

    maxBytes = lib.mkOption {
      type = lib.types.ints.positive;
      default = 256 * 1024 * 1024;
      description = "Maximum aggregate clipboard payload size.";
    };

    pollIntervalMs = lib.mkOption {
      type = lib.types.ints.between 20 5000;
      default = 75;
      description = "Clipboard polling interval in milliseconds.";
    };

    headlessX11 = lib.mkEnableOption "a private Xvfb clipboard for headless Linux hosts";

    headlessWayland = lib.mkEnableOption ''
      a private headless sway clipboard for headless Linux hosts. Sessions get
      WAYLAND_DISPLAY pointing at it and the real wl-clipboard tools'';

    sessionDisplay = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Set DISPLAY to this value in the Home Manager session environment.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !cfg.headlessX11 || pkgs ? xorg-server;
        message = "services.ssh-clipboard.headlessX11 requires pkgs.xorg-server";
      }
      {
        assertion = !(cfg.headlessX11 && cfg.headlessWayland);
        message = "services.ssh-clipboard.headlessX11 and headlessWayland are mutually exclusive";
      }
    ];

    home = {
      packages = [
        cfg.package
      ]
      ++ lib.optionals cfg.headlessX11 [
        wlCopyShim
        wlPasteShim
      ]
      ++ lib.optional cfg.headlessWayland wlClipboardHeadless;
      sessionVariables = lib.mkMerge [
        (lib.mkIf (cfg.sessionDisplay != null) {
          DISPLAY = cfg.sessionDisplay;
        })
        (lib.mkIf cfg.headlessWayland {
          WAYLAND_DISPLAY = waylandSocket;
        })
      ];
      file.".local/bin/ssh-clipboard".source = "${cfg.package}/bin/ssh-clipboard";
    };
    xdg.configFile."ssh-clipboard/config.json".source = configFile;

    systemd.user = {
      services = {
        ssh-clipboard-xvfb = lib.mkIf cfg.headlessX11 {
          Unit.Description = "Private virtual X11 display for ssh-clipboard";
          Service = {
            ExecStart = "${pkgs.xorg-server}/bin/Xvfb :99 -screen 0 1280x720x24 -nolisten tcp -noreset";
            Restart = "on-failure";
            RestartSec = 1;
          };
          Install.WantedBy = [ "default.target" ];
        };

        ssh-clipboard-sway = lib.mkIf cfg.headlessWayland {
          Unit.Description = "Private headless Wayland compositor for ssh-clipboard";
          Service = {
            ExecStart = "${lib.getExe pkgs.sway} --config ${swayConfig}";
            ExecStartPost = "${waitForSocket}";
            ExecStopPost = "${pkgs.coreutils}/bin/rm -f %t/${waylandSocket}";
            Environment = [
              "WLR_BACKENDS=headless"
              "WLR_LIBINPUT_NO_DEVICES=1"
              "WLR_RENDERER=pixman"
            ];
            Restart = "on-failure";
            RestartSec = 1;
          };
          Install.WantedBy = [ "default.target" ];
        };

        ssh-clipboard = {
          Unit = {
            Description = "Native encrypted clipboard synchronization over SSH";
            After = serviceAfter;
            Wants = serviceWants;
            # A restarted compositor drops the daemon's Wayland connection
            PartOf =
              lib.optional cfg.headlessWayland "ssh-clipboard-sway.service"
              ++ lib.optional (!headless) "graphical-session.target";
            # Never give up permanently with start-limit-hit if the display
            # isn't ready yet during session startup
            StartLimitIntervalSec = 0;
          };
          Service = {
            ExecStart = "${cfg.package}/bin/ssh-clipboard daemon";
            Environment = serviceEnvironment;
            Restart = "always";
            RestartSec = 2;
            RestartSteps = 5;
            RestartMaxDelaySec = 30;
          };
          Install.WantedBy = [ serviceWantedBy ];
        };

        # ssh-clipboard can keep owning the selection after its X11 server thread
        # failed (MaximumRequestLengthExceeded on large images); every clipboard
        # reader then hangs until the daemon is restarted.
        ssh-clipboard-watchdog = lib.mkIf cfg.headlessX11 {
          Unit = {
            Description = "Restart ssh-clipboard when its clipboard stops answering";
            After = [ "ssh-clipboard.service" ];
          };
          Service = {
            Type = "oneshot";
            ExecStart = lib.getExe watchdog;
            Environment = [ "DISPLAY=:99" ];
          };
        };
      };

      timers.ssh-clipboard-watchdog = lib.mkIf cfg.headlessX11 {
        Unit.Description = "Probe the ssh-clipboard X11 clipboard every minute";
        Timer = {
          OnActiveSec = "1min";
          OnUnitActiveSec = "1min";
        };
        Install.WantedBy = [ "timers.target" ];
      };
    };
  };
}
