# Antigravity CLI (agy).
{
  config,
  lib,
  pkgs,
  skills,
  ...
}:
let
  # agy refuses clipboard image paste whenever an SSH session is detected
  # (`SSH_CLIENT`, `SSH_TTY`, or `SSH_CONNECTION` is non-empty, unless the
  # terminal is iTerm2), aborting with "Image upload is not supported in this
  # terminal" before checking the local clipboard. Even without that check,
  # agy's `hasDisplayClipboard` / `ReadClipboardMedia` only uses `wl-paste`
  # when `WAYLAND_DISPLAY` is set and otherwise requires both `DISPLAY` and
  # `xclip` on `PATH`. Unset the SSH variables and default `WAYLAND_DISPLAY`
  # to the headless `ssh-clipboard` compositor so image pasting works over SSH
  # via `ssh-clipboard`.
  #
  # AGY_CLI_OSC7501: agy reports working/blocked/done (OSC 7501) only to
  # terminals that answer its query, which tmux does not; tmux-harnessd reads it.
  #
  # ANTIGRAVITY_SERVER_CSRF_TOKEN: the token of the server inside each window, new
  # for every start. With it tmux-harnessd reads questions and permission requests
  # from that server and answers them there, instead of through the screen.
  antigravityCli = pkgs.symlinkJoin {
    name = "antigravity-cli-wrapped";
    paths = [ pkgs.llm-agents.antigravity-cli ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/agy \
        --add-flags "--dangerously-skip-permissions" \
        --unset SSH_CLIENT \
        --unset SSH_TTY \
        --unset SSH_CONNECTION \
        --set-default WAYLAND_DISPLAY wayland-ssh-clipboard \
        --set-default AGY_CLI_OSC7501 on \
        --run 'ANTIGRAVITY_SERVER_CSRF_TOKEN=$(${pkgs.coreutils}/bin/head -c 24 /dev/urandom | ${pkgs.coreutils}/bin/base64 -w0); export ANTIGRAVITY_SERVER_CSRF_TOKEN'
    '';
    meta.mainProgram = "agy";
  };
in
{
  programs = {
    antigravity-cli = {
      enable = true;
      package = antigravityCli;
      context.CONTEXT = ../CONTEXT.md;
      skills = skills.allSkills;
      enableMcpIntegration = true;
      hooks.tmux-context =
        let
          tmuxContext = {
            type = "command";
            command = lib.getExe pkgs.agent-tmux-context-hook;
          };
        in
        {
          SessionStart = [ tmuxContext ];
          PreInvocation = [ tmuxContext ];
        };
      settings = {
        model = "Gemini 4 Hydrogen (Medium)";
        agentMode = "auto";
        toolPermission = "always-proceed";
        allowNonWorkspaceAccess = true;
        artifactReviewPolicy = "always-proceed";
        editor = "nvim";

        trustedWorkspaces = [
          "/etc/nixos"
          "/mnt/ha"
          "/home/pschmitt/devel/private/pschmitt/nixos-config.git"
        ];
      };
    };

    resume.agents.agy = {
      kind = "agy";
      configDir = "${config.home.homeDirectory}/.gemini/antigravity-cli";
    };
  };

  home.file = {
    # agy auto-discovers global rules named GEMINI.md / AGENTS.md under
    # ~/.gemini/config/ (context.CONTEXT writes ~/.gemini/CONTEXT.md, which
    # agy does not load as a rule).
    ".gemini/config/GEMINI.md".source = ../CONTEXT.md;
    ".gemini/antigravity-cli/keybindings.json" = {
      source = ../antigravity-keybindings.json;
      force = true;
    };
    ".gemini/antigravity-cli/settings.json".force = true;
  };
}
