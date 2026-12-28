# Custom packages shared by the flake outputs and overlays.

{
  pkgs,
  inputs,
}:

let
  # The flake's packages output imports this file without overlays, so
  # pkgs.stable only exists when called through the overlay.
  stablePkgs = pkgs.stable or inputs.nixpkgs-stable.legacyPackages.${pkgs.stdenv.hostPlatform.system};
  zsh-tools = pkgs.callPackage ./zsh-tools { inherit inputs; };
  font-resizer = pkgs.python3Packages.callPackage ./fonts/font-resizer { };
  # Hoisted so obs-control can depend on them (not top-level nixpkgs attrs).
  emoji-fzf = pkgs.callPackage ./emoji-fzf { };
  ha-tts = pkgs.callPackage ./local/ha-tts { };
  # Hoisted so scan-tools can depend on it.
  scansnack = pkgs.python3Packages.callPackage ./scansnack { };
  soundboard = pkgs.callPackage ./local/soundboard { inherit ha-tts; };
  timew-is-on = pkgs.callPackage ./local/timew-is-on { };
  timew-total = pkgs.callPackage ./local/timew-total { };
  timew-status = pkgs.callPackage ./local/timew-status {
    inherit timew-is-on timew-total;
  };
  osd = pkgs.callPackage ./local/osd { };
  screencast-state = pkgs.callPackage ./local/screencast-state { };
  ComicCodeNF = pkgs.callPackage ./fonts/ComicCodeNF { inherit font-resizer; };
  msteams-mcp = pkgs.callPackage ./msteams-mcp {
    inherit (inputs) teams-auth-source;
    browser-daemon-client =
      inputs.browser-daemon.packages.${pkgs.stdenv.hostPlatform.system}.browser-daemon-client;
  };
  msoutlook-mcp = pkgs.callPackage ./msoutlook-mcp { };
  oci-consistent-device-naming = pkgs.callPackage ./oci/oci-consistent-device-naming { };
  # Hoisted so og-local can depend on it.
  og-local-model = pkgs.callPackage ./og-local-model { };
in
{
  # local pkgs
  mickey = pkgs.callPackage "${inputs.mickey}/nix/package.nix" { };
  android-skills = pkgs.callPackage ./android-skills { };
  agent-secret-guard = pkgs.callPackage ./local/agent-secret-guard { };
  agent-secret-scan = pkgs.callPackage ./local/agent-secret-scan { };
  agent-tmux-context-hook = pkgs.callPackage ./local/agent-tmux-context-hook { };
  bluez-headset-callback = pkgs.callPackage ./local/bluez-headset-callback { inherit osd; };
  caffeine = pkgs.callPackage ./local/caffeine { };
  custom-keymaps = pkgs.callPackage ./local/custom-keymaps { };
  codexbar = pkgs.callPackage ./local/codexbar { };
  ms-teams = pkgs.callPackage ./local/ms-teams { inherit inputs; };
  network-location = pkgs.callPackage ./local/network-location { };
  mullvad-expiration = pkgs.callPackage ./local/mullvad-expiration { };
  inherit osd;
  fzf-preview = pkgs.callPackage ./local/fzf-preview { };
  ldif2json = pkgs.callPackage ./local/ldif2json { };
  pinentry-guess = pkgs.callPackage ./local/pinentry-guess { };
  pycolumn = pkgs.callPackage ./local/pycolumn { };
  print-scan-web = pkgs.callPackage ./local/print-scan-web { };
  scan-tools = pkgs.callPackage ./local/scan-tools { inherit scansnack; };
  inherit scansnack;
  teams-messages = pkgs.callPackage ./local/teams-messages { inherit inputs; };
  yup = pkgs.callPackage ./local/yup { };
  obs-control = pkgs.callPackage ./local/obs-control {
    inherit
      inputs
      emoji-fzf
      soundboard
      osd
      ;
    inherit (pkgs) walker;
  };
  inherit screencast-state;
  inherit ha-tts soundboard;
  xcp = pkgs.callPackage ./local/xcp { };
  notify-send-osc = pkgs.callPackage ./local/notify-send-osc { };
  zebra = pkgs.callPackage ./local/zebra { };
  zhj = pkgs.callPackage ./local/zhj { };
  systemctl-service-exec = pkgs.callPackage ./local/systemctl-service-exec { };
  inherit
    timew-is-on
    timew-status
    timew-total
    ;
  walker-menu = pkgs.callPackage ./local/walker-menu {
    inherit emoji-fzf soundboard;
  };

  bichon-mcp = pkgs.callPackage ./bichon-mcp { };
  blip = pkgs.callPackage ./blip { };
  browser-daemon = inputs.browser-daemon.packages.${pkgs.stdenv.hostPlatform.system}.default;
  # Personal tools pinned as flake inputs, also available through the additions overlay.
  bunq = inputs.bunq-sh.packages.${pkgs.stdenv.hostPlatform.system}.bunq;
  # Its Android build tools (aapt) support x86_64-linux, but not aarch64-linux:
  # say so, or CI tries to evaluate it there.
  declaroid =
    inputs.declaroid.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs
      (oldAttrs: {
        meta = (oldAttrs.meta or { }) // {
          platforms = [ "x86_64-linux" ];
        };
      });
  jcalapi = inputs.jcalapi.packages.${pkgs.stdenv.hostPlatform.system}.default;
  jellysync = inputs.jellysync.packages.${pkgs.stdenv.hostPlatform.system}.default;
  ldifj = inputs.ldifj.packages.${pkgs.stdenv.hostPlatform.system}.default;
  luks-mount = inputs.luks-mount.packages.${pkgs.stdenv.hostPlatform.system}.default;
  myl = inputs.myl.packages.${pkgs.stdenv.hostPlatform.system}.myl;
  myl-discovery = inputs.myl-discovery.packages.${pkgs.stdenv.hostPlatform.system}.myl-discovery;
  nbx = inputs.nbx.packages.${pkgs.stdenv.hostPlatform.system}.default;
  obs-cli = inputs.obs-cli.packages.${pkgs.stdenv.hostPlatform.system}.obs-cli;
  printlabel = inputs.printlabel.packages.${pkgs.stdenv.hostPlatform.system}.default;
  ruamel-fmt = inputs.ruamel-fmt.packages.${pkgs.stdenv.hostPlatform.system}.ruamel-fmt;
  sendmyl = inputs.sendmyl.packages.${pkgs.stdenv.hostPlatform.system}.sendmyl;
  shelly-ble-rpc = inputs.shelly-ble-rpc.packages.${pkgs.stdenv.hostPlatform.system}.default;
  slack-react = inputs.slack-react.packages.${pkgs.stdenv.hostPlatform.system}.slack-react;
  tdc = inputs.tdc.packages.${pkgs.stdenv.hostPlatform.system}.tdc;
  tmux-agentbar = inputs.tmux-agentbar.packages.${pkgs.stdenv.hostPlatform.system}.default;
  tmux-harness = inputs.tmux-harness.packages.${pkgs.stdenv.hostPlatform.system}.default;
  tmux-slay = inputs.tmux-slay.packages.${pkgs.stdenv.hostPlatform.system}.default;
  tsvtool = inputs.tsvtool.packages.${pkgs.stdenv.hostPlatform.system}.default;
  vodafone-station-cli =
    inputs.vodafone-station-cli.packages.${pkgs.stdenv.hostPlatform.system}.vodafone-station-cli;
  zellij-agentbar = inputs.tmux-agentbar.packages.${pkgs.stdenv.hostPlatform.system}.zellij-agentbar;
  cdpcurl = pkgs.callPackage ./cdpcurl { };
  desktui = pkgs.callPackage ./desktui { };
  inherit emoji-fzf;
  go-hass-agent = pkgs.callPackage ./go-hass-agent { };
  hyprland-share-picker-gtk = pkgs.callPackage ./hyprland-share-picker-gtk { };
  hyprevents = pkgs.callPackage ./hyprevents { };
  # Hypruse 0.13 requires MCP 1.x; the unstable package set now has MCP 2.x.
  hypruse = stablePkgs.python3Packages.callPackage ./hypruse {
    inherit (pkgs)
      grim
      hyprland
      systemd
      wl-clipboard
      wtype
      ;
  };
  immich-face-to-album = pkgs.callPackage ./immich-face-to-album { };
  immich-mcp = pkgs.callPackage ./immich-mcp { };
  jsonrepair = pkgs.callPackage ./jsonrepair { };
  ketall = pkgs.callPackage ./ketall { };
  libfprint-focaltech = pkgs.callPackage ./libfprint-focaltech { };
  linkding-cli = pkgs.callPackage ./linkding-cli { };
  lumine-capture = pkgs.callPackage ./lumine-capture { };
  lnxlink = pkgs.python3Packages.callPackage ./lnxlink { };
  mmonit = pkgs.callPackage ./mmonit { };
  inherit msteams-mcp;
  inherit msoutlook-mcp;
  native-client = pkgs.callPackage ./native-client { };
  opsgenie-cli = pkgs.callPackage ./opsgenie-cli { };
  orbiscreen = pkgs.callPackage ./orbiscreen { };
  playconsole-cli = pkgs.callPackage ./playconsole-cli { };
  # The client for ad-hoc build workers (github:pschmitt/rworker), built
  # with this nixpkgs; `.override` takes extraRuntimeInputs and
  # sshControlMaster (TermuxPP, browser-daemon's provider).
  inherit (inputs.rworker.overlays.default pkgs pkgs) rworker;
  shellyctl = pkgs.callPackage ./shellyctl { };
  slack-mcp-server = pkgs.callPackage ./slack-mcp-server { };
  skills-ref = pkgs.callPackage ./skills-ref { };
  skills-lint = pkgs.callPackage ./skills-lint { };
  ssh-clipboard = pkgs.callPackage ./ssh-clipboard { };
  still = pkgs.callPackage ./still { };
  stui = pkgs.callPackage ./stui { };
  syncthingtui = pkgs.callPackage ./syncthingtui { };
  teams-live = inputs.teams-live.packages.${pkgs.stdenv.hostPlatform.system}.default;
  inherit (inputs.termuxpp.lib.adbShell.packagesFor pkgs) tpp-adb-shell;
  tailscale-mcp = pkgs.callPackage ./tailscale-mcp { };
  techo5-sparrow = pkgs.callPackage ./techo5-sparrow { };
  tewi = pkgs.callPackage ./tewi { };
  timewarrior-jirapush = pkgs.callPackage ./timewarrior-jirapush { };
  todoist-cli = pkgs.callPackage ./todoist-cli { };
  todoist-mcp = pkgs.callPackage ./todoist-mcp { };
  inherit (zsh-tools)
    kubectl-ksh
    kubectl-socks5-proxy
    kubectl-watch
    netbird-cli
    tesmart-cli
    zsh-diff-so-fancy
    ;
  withoutbg = pkgs.python3Packages.callPackage ./withoutbg { };
  yank-osc52 = pkgs.callPackage ./yank-osc52 { };
  # Upstream pins bleak<3 and websockets<17, which the unstable set has moved past.
  yow-bridge = stablePkgs.callPackage ./yow-bridge { };

  # oci pkgs
  inherit oci-consistent-device-naming;
  oracle-cloud-agent = pkgs.callPackage ./oci/oracle-cloud-agent { };
  oci-kexec-installer-aarch64-linux =
    (pkgs.callPackage ./oci/oci-kexec-installer {
      inherit inputs oci-consistent-device-naming;
      system = "aarch64-linux";
    }).overrideAttrs
      (oldAttrs: {
        meta = (oldAttrs.meta or { }) // {
          platforms = [ "aarch64-linux" ];
        };
      });

  # Fonts
  ComicCode = pkgs.callPackage ./fonts/ComicCode { };
  inherit ComicCodeNF;
  MonoLisa = pkgs.callPackage ./fonts/MonoLisa { };
  MonoLisaNF = pkgs.callPackage ./fonts/MonoLisaNF { };
  MonoLisa-Custom = pkgs.callPackage ./fonts/MonoLisa-Custom { };
  MonoLisa-CustomNF = pkgs.callPackage ./fonts/MonoLisa-CustomNF { };

  inherit og-local-model;
  og-local = pkgs.callPackage ./og-local { inherit og-local-model; };
  secretgate = pkgs.python3Packages.callPackage ./secretgate { };
  codex-plugin-cc = pkgs.callPackage ./codex-plugin-cc { };
  concord-mcp = pkgs.callPackage ./concord-mcp { };
  tmux-mcp = pkgs.callPackage ./tmux-mcp { };
  tmux-mcp-compat = pkgs.callPackage ./tmux-mcp-compat { };

  quickshell-overview = pkgs.callPackage ./quickshell-overview { };

  falcon-sensor-wiit = pkgs.callPackage ./falcon-sensor-wiit { inherit inputs; };
}
# nixpp, the TermuxPP helpers and the tmux and zellij plugins, built with our
# Nixpkgs: every host and phone uses them as pkgs.* (tmux-termuxpp,
# zellij-termuxpp, nixpp, termuxpp-*). nixbot builds the x86_64-only Android
# runtime (nixpp-runtime-termux), which the aarch64 guest systems substitute.
// inputs.termuxpp.lib.nixpp.packagesFor pkgs
// inputs.termuxpp.lib.tmux.packagesFor pkgs
// inputs.termuxpp.lib.zellij.packagesFor pkgs
