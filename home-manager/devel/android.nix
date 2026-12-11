{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  system = pkgs.stdenv.hostPlatform.system;

  gpcConfigPath = "${config.xdg.configHome}/gpc/config.json";

  # Devices with a scrcpy::DEVICE alias (private zsh plugin scrcpy.zsh)
  scrcpyDevices = [
    "mp4"
    "p11"
    "px5"
    "zf10"
  ];

  scrcpyDesktop = pkgs.writeShellApplication {
    name = "scrcpy-desktop";
    runtimeInputs = [
      pkgs.jq
      pkgs.libnotify
      pkgs.util-linux # flock
      pkgs.zhj
    ];
    text = builtins.readFile ./scripts/scrcpy-desktop.sh;
  };

  # playconsole-cli hardcodes $HOME/.playconsole-cli/config.json as its config
  # default and has no XDG support, so pin --config to an XDG path instead.
  gpc = pkgs.symlinkJoin {
    name = "playconsole-cli-xdg";
    paths = [ pkgs.playconsole-cli ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/gpc --add-flags "--config ${gpcConfigPath}"
    '';
  };
in
{
  imports = [
    inputs.declaroid.homeManagerModules.default
    ../../android/zf10.nix
  ];

  sops = {
    secrets."termuxpp/adb_devices" = {
      mode = "0600";
      path = "${config.xdg.configHome}/termuxpp/adb-devices.json";
      sopsFile = config.host.sopsDefaultFile;
    };

    secrets."google-play/service-account-json" = {
      mode = "0600";
      sopsFile = config.host.sopsDefaultFile;
    };

    templates."gpc-config" = {
      path = gpcConfigPath;
      mode = "0600";
      content = builtins.toJSON {
        default_profile = "default";
        profiles.default = {
          name = "default";
          credentials_path = config.sops.secrets."google-play/service-account-json".path;
        };
      };
    };
  };

  home.packages = with pkgs; [
    aapt # aapt2, e.g. `aapt2 dump badging some.apk`
    android-tools # adb + fastboot
    # adb::screenshot: extract a frame from a scrcpy recording. Low priority so
    # ffmpeg-full (gui/media.nix) wins the bin/ffmpeg collision where both exist.
    (lib.lowPrio ffmpeg-headless)
    gpc # playconsole-cli — Google Play Console CLI, wrapped for XDG config
    inputs.tsvtool.packages.${system}.default # pretty TSV/JSON/YAML/TOML tables, used by declaroid's devices/diff output
    pmbootstrap
    scrcpy
  ];

  # One launcher per device: focuses the device's open scrcpy window, or
  # starts scrcpy when there is none.
  xdg.desktopEntries = lib.listToAttrs (
    map (
      device:
      lib.nameValuePair "scrcpy-${device}" {
        name = "scrcpy (${device})";
        genericName = "Android Remote Control";
        comment = "Display and control the ${device} Android device";
        exec = "${lib.getExe scrcpyDesktop} ${device}";
        icon = "scrcpy";
        terminal = false;
        categories = [
          "Utility"
          "RemoteAccess"
        ];
      }
    ) scrcpyDevices
  );

  # Devices move from YAML (android/*.yaml) to Nix one at a time: zf10 is
  # declared in android/zf10.nix, the others stay YAML in the live checkout
  # (extraConfigs, absolute paths). declaroid's module writes a meta config
  # over both to ~/.config/declaroid/apps.yaml, so `apply` with no -c never
  # falls back to a stale or wrong default config.
  #
  # bundle: `apply` installs the APKs pinned in android/*.lock.json from the
  # checkout's android-apks output, built on demand (substituted from
  # Circus), so they stay out of this closure.
  programs.declaroid =
    let
      checkout = "${config.home.homeDirectory}/devel/private/pschmitt/nixos-config.git";
    in
    {
      enable = true;
      extraConfigs = map (name: "${checkout}/android/${name}.yaml") [
        "mp4"
        "px5"
      ];
      bundle = "git+file://${checkout}#android-apks";
    };
}
