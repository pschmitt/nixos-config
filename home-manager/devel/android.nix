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

  # One scrcpy launcher per device. `adbhub scrcpy` (the adbhub CLI, with
  # scrcpy and adb bundled) focuses the device's open window or connects
  # through the adbhub cluster (a phone on this host's USB directly, others
  # tunnelled from the hub) and reconnects until the window is closed.
  adbhubCli = inputs.adbhub.packages.${system}.adbhub;
  scrcpyDevices = [
    "mp4"
    "p11"
    "px5"
    "zf10"
  ];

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
    # for `declaroid fetch --push`
    ./niks3.nix
  ];

  sops = {
    secrets = {
      "termuxpp/adb_devices" = {
        mode = "0600";
        path = "${config.xdg.configHome}/termuxpp/adb-devices.json";
        sopsFile = config.host.sopsDefaultFile;
      };

      # px5's APatch superkey: declaroid loads root grants into the kernel with
      # it instead of asking for a reboot (root.superkey_file in android/px5.nix).
      "declaroid/px5/apatch_superkey" = {
        mode = "0600";
        path = "${config.xdg.configHome}/declaroid/px5-apatch.key";
        sopsFile = config.host.sopsDefaultFile;
      };

      "google-play/service-account-json" = {
        mode = "0600";
        sopsFile = config.host.sopsDefaultFile;
      };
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

  # One launcher per device (see adbhubCli above).
  xdg.desktopEntries = lib.listToAttrs (
    map (
      device:
      lib.nameValuePair "scrcpy-${device}" {
        name = "scrcpy (${device})";
        genericName = "Android Remote Control";
        comment = "Display and control the ${device} Android device";
        exec = "${lib.getExe adbhubCli} scrcpy --notify ${device}";
        icon = "scrcpy";
        terminal = false;
        categories = [
          "Utility"
          "RemoteAccess"
        ];
      }
    ) scrcpyDevices
  );

  # The device configs are the flake's declaroidConfigurations
  # (android/*.nix). declaroid's module writes a meta config over them to
  # ~/.config/declaroid/apps.yaml, so `apply` with no -c applies them all.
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
      configurations = inputs.self.declaroidConfigurations;
      # `declaroid lock` writes android/<device>.lock.json here.
      source = checkout;
      bundle = "git+file://${checkout}#android-apks";
      # `declaroid fetch` and `lock` push the APKs they add to the S3 cache
      # (pinned: niks3 collects unpinned closures after 5 days), so that CI,
      # the build hosts and adbhub can substitute the Play ones.
      push.enable = true;
    };
}
