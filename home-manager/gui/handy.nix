# Handy: offline speech-to-text (Whisper/Parakeet), https://handy.computer.
# Hold Super+V, speak, release: the text is pasted at the cursor.
#
# The model is fetched by Nix and dropped into Handy's models dir (Handy
# treats catalog files found there as downloaded). Handy owns its settings
# file, so the settings below are merged into it on every service start;
# everything else stays editable in Handy's settings window.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  h = import ./hyprland/lua-helpers.nix { inherit lib; };
  handy = lib.getExe pkgs.handy;
  # Pauses playing media while the key is held, resumes it on release.
  ptt = lib.getExe (
    pkgs.writeShellApplication {
      name = "handy-ptt";
      runtimeInputs = [
        pkgs.handy
        pkgs.playerctl
      ];
      text = builtins.readFile ./scripts/handy-ptt.sh;
    }
  );
  dataDir = "${config.xdg.dataHome}/com.pais.handy";

  # From Handy's model catalog (src-tauri/src/catalog/catalog.json):
  # "Best accuracy across 25 European languages" (German and English
  # included) with language detection, default quant.
  model = rec {
    repo = "handy-computer/parakeet-ultra-gguf";
    filename = "parakeet-ultra-Q8_0.gguf";
    # Handy's model id is "<repo>/<filename>", not the catalog id.
    id = "${repo}/${filename}";
    file = pkgs.fetchurl {
      url = "https://huggingface.co/${repo}/resolve/39eeb55181f0d354fd934f06e92fd8d5037fed8e/${filename}";
      sha256 = "007a59761e9258779f189df396b50d12b83bb5b79e66df4b955c230d2f2a0a59";
    };
  };

  settings = {
    selected_model = model.id;
    # Detected per recording.
    selected_language = "auto";
    # The noise-suppressed mic from ./microphone.nix (node.description).
    # The default source (soundboard.nix's meeting_source) gave Handy only
    # digital silence.
    selected_microphone = "Microphone (RNNoise)";
    start_hidden = true;
    onboarding_completed = true;
    # Nix manages the version.
    update_checks_enabled = false;
    show_whats_new_on_update = false;
  };

  applySettings = pkgs.writeShellApplication {
    name = "handy-apply-settings";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      store=${lib.escapeShellArg "${dataDir}/settings_store.json"}
      # First start: Handy writes its defaults and auto-selects the only
      # downloaded model; the next start applies the rest.
      [[ -f "$store" ]] || exit 0
      tmp="$(mktemp "$store.XXXXXX")"
      jq --argjson s ${lib.escapeShellArg (builtins.toJSON settings)} \
        '.settings += $s' "$store" > "$tmp"
      mv "$tmp" "$store"
    '';
  };
in
{
  home.packages = [ pkgs.handy ];

  xdg.dataFile."com.pais.handy/models/${model.filename}".source = model.file;

  systemd.user.services.handy = {
    Unit = {
      Description = "Handy speech-to-text";
      Documentation = "https://handy.computer";
      After = [ "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
      X-Restart-Triggers = [ applySettings ];
    };
    Service = {
      ExecStartPre = lib.getExe applySettings;
      ExecStart = "${handy} --start-hidden";
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # Wayland has no global shortcuts for Handy; drive it from Hyprland.
  # Push-to-talk: toggle on press, toggle again on release.
  wayland.windowManager.hyprland.settings.bind = [
    (h.execBind "SUPER + V" "${ptt} start")
    (h.bindOpts "SUPER + V" (h.exec "${ptt} stop") { release = true; })
  ];
}
