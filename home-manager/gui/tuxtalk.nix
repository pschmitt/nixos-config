# TuxTalk: offline push-to-talk dictation (Parakeet/Whisper),
# https://github.com/ronb1964/TuxTalk. Trial replacement for Handy (./handy.nix).
# Hold Super+V, speak, release: the text is typed at the cursor.
#
# Wraps the upstream AppImage (nixpkgs lacks text2num for a source build).
# Hyprland drives it over D-Bus (`tuxtalk --start/--stop`), so upstream's
# root "tuxtalk-hotkeys" helper service is not needed. Typing still needs
# write access to /dev/uinput: hardware.uinput.enable plus the "uinput"
# group for the user on the NixOS side.
#
# Nix also replaces the first-run wizard: it provides the Vulkan engine and
# the Parakeet Ultra model (the files and SHA256s TuxTalk itself downloads,
# see whisper_vulkan.py and parakeet_ultra.py in the source), marks setup as
# done and merges `settings` into config.toml on every start. Everything
# else stays editable in TuxTalk's Preferences.
{
  lib,
  pkgs,
  ...
}:
let
  pname = "tuxtalk";
  version = "0.26.0";

  extracted = pkgs.appimageTools.extract {
    inherit pname version;
    src = pkgs.fetchurl {
      url = "https://github.com/ronb1964/TuxTalk/releases/download/v${version}/TuxTalk-v${version}-x86_64.AppImage";
      hash = "sha256-akDXj5NxzLCxeDtW1VByZvDN+UnakrLrksRus/2Dfyo=";
    };
  };

  # TuxTalk pastes with Ctrl+Shift+V only into window classes it knows as
  # terminals (exact match, no setting); our kitty classes got Ctrl+V,
  # which zsh reads as quoted-insert and shows as "^".
  patched = pkgs.runCommand "${pname}-${version}-patched" { } ''
    cp -r ${extracted} $out
    chmod -R u+w $out
    f="$(find $out -path '*/tuxtalk/window_classes.py' -print -quit)"
    substituteInPlace "$f" \
      --replace-fail '"kitty",' '"kitty", "kitty-tmux", "kitty-scratchpad",'
    find "$(dirname "$f")" -name 'window_classes.*.pyc' -delete
  '';

  release = "https://github.com/ronb1964/TuxTalk/releases/download";

  # The engine build TuxTalk ${version} expects (ENGINE_VERSION/ENGINE_BUILD
  # in whisper_vulkan.py); check it when bumping the AppImage.
  engine = rec {
    version = "1.9.5";
    build = 2;
    name = "talktype-whisper-vulkan-${version}";
    dir = "whisper-vulkan/${version}-b${toString build}/${name}";
    src = pkgs.fetchurl {
      url = "${release}/whisper-vulkan-${version}-b${toString build}/${name}-b${toString build}-x64.tar.gz";
      sha256 = "eb4afebecb3119d84ca66022b76e099ec59cf5e34fe3d31bdd2d7a42f7f8a72a";
    };
    unpacked = pkgs.runCommand name { } ''
      mkdir -p $out
      tar -xzf ${src} -C $out --strip-components=1
    '';
  };

  # Parakeet Ultra for the graphics card (GPU_FILE in parakeet_ultra.py).
  model = pkgs.fetchurl {
    url = "${release}/parakeet-ultra-1/ggml-parakeet-ultra-q8_0.bin";
    sha256 = "fa28ec8c6afd9893da9829ec9f2fa908a60bc0fbebd37fd60bbd2f0953076fb2";
  };

  # The local AI behind "AI corrections": llama.cpp's Vulkan llama-server
  # and Qwen3.5 4B (LLAMA_* and MODEL_* in ai_download.py, the model's
  # commit and SHA256 in hub_pins.py). TuxTalk finds the model in the
  # Hugging Face cache at that pinned commit.
  ai = rec {
    tag = "b11200";
    engine = pkgs.runCommand "llama-${tag}" { } ''
      mkdir -p $out
      tar -xzf ${
        pkgs.fetchurl {
          url = "https://github.com/ggml-org/llama.cpp/releases/download/${tag}/llama-${tag}-bin-ubuntu-vulkan-x64.tar.gz";
          sha256 = "376b003154a33bf1139302f66865fcd3dd0ce19a9b5b956dcc8b52b0962515ea";
        }
      } -C $out --strip-components=1
    '';
    repo = "unsloth/Qwen3.5-4B-GGUF";
    rev = "e87f176479d0855a907a41277aca2f8ee7a09523";
    file = "Qwen3.5-4B-Q4_K_M.gguf";
    model = pkgs.fetchurl {
      url = "https://huggingface.co/${repo}/resolve/${rev}/${file}";
      sha256 = "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4";
    };
  };

  settings = {
    # Parakeet (Ultra, once its file is there) on the Vulkan engine.
    model = "parakeet-v3";
    device = "vulkan";
    language_mode = "auto";
    injection_mode = "auto";
    # Super+V (dictation-ptt) drives it over D-Bus. Without a hold key its
    # dictation service exits after loading the model, so every --start
    # would wait for it and be cancelled; F24 keeps it running and is a key
    # no keyboard here has (the wizard's F8 would dictate on F8).
    hotkey = "F24";
    toggle_hotkey = "";
    # dictation-ptt pauses media and handles the meeting mic.
    pause_media = false;
    # Nix manages the version and the systemd service starts it.
    auto_check_updates = false;
    launch_at_login = false;
    recommend_notice_shown = true;
    # Chosen in Preferences on ge2.
    ai_corrections = true;
    live_text = true;
    remove_fillers = true;
  };

  applySettings = pkgs.writeShellApplication {
    name = "tuxtalk-apply-settings";
    runtimeInputs = [ pkgs.yq ];
    text = ''
      dir="''${XDG_CONFIG_HOME:-$HOME/.config}/tuxtalk"
      store="$dir/config.toml"
      mkdir -p "$dir"
      [[ -f "$store" ]] || : > "$store"
      tmp="$(mktemp "$store.XXXXXX")"
      # shellcheck disable=SC2016 # $s is tomlq's (jq) variable
      tomlq -t --argjson s ${lib.escapeShellArg (builtins.toJSON settings)} \
        '. * $s' "$store" > "$tmp"
      mv "$tmp" "$store"
    '';
  };

  tuxtalk = pkgs.appimageTools.wrapAppImage {
    inherit pname version;
    src = patched;
    meta = {
      description = "Offline push-to-talk dictation for Linux";
      homepage = "https://github.com/ronb1964/TuxTalk";
      license = lib.licenses.mit;
      platforms = [ "x86_64-linux" ];
      mainProgram = "tuxtalk";
      sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    };
  };
in
{
  home.packages = [ tuxtalk ];

  # force: replaces what the wizard downloaded on hosts that ran it.
  xdg.dataFile = {
    "TuxTalk/.first_run_done" = {
      text = "done";
      force = true;
    };
    "TuxTalk/${engine.dir}" = {
      source = engine.unpacked;
      recursive = true;
      force = true;
    };
    "TuxTalk/parakeet-ultra/ggml-parakeet-ultra-q8_0.bin" = {
      source = model;
      force = true;
    };
    "TuxTalk/ai-engine/${ai.tag}/llama-${ai.tag}" = {
      source = ai.engine;
      recursive = true;
      force = true;
    };
  };

  xdg.cacheFile."huggingface/hub/models--${
    builtins.replaceStrings [ "/" ] [ "--" ] ai.repo
  }/snapshots/${ai.rev}/${ai.file}" =
    {
      source = ai.model;
      force = true;
    };

  systemd.user.services.tuxtalk = {
    Unit = {
      Description = "TuxTalk dictation";
      Documentation = "https://github.com/ronb1964/TuxTalk";
      After = [ "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
      X-Restart-Triggers = [ applySettings ];
    };
    Service = {
      ExecStartPre = lib.getExe applySettings;
      ExecStart = lib.getExe tuxtalk;
      # Record the denoised mic, not the default source (the meeting mic,
      # which dictation push-to-talk silences). Playback falls back to the
      # default sink. Works for ALSA (PortAudio) and PipeWire clients.
      Environment = [ "PIPEWIRE_NODE=rnnoise_source" ];
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # Push-to-talk: start on press, stop on release.
  wayland.windowManager.hyprland.settings.bind = import ./dictation-ptt.nix { inherit lib pkgs; } {
    start = "${lib.getExe tuxtalk} --start";
    stop = "${lib.getExe tuxtalk} --stop";
  };
}
