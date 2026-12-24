# Codex: model shortcuts, trusted projects and settings.
{
  config,
  lib,
  oglSecretgate,
  pkgs,
  skills,
  ...
}:
let
  codexModel = pkgs.writeShellApplication {
    name = "codex-model";
    runtimeInputs = [
      config.programs.codex.package
      pkgs.jq
    ];
    text = builtins.readFile ../scripts/codex-model.sh;
  };

  codexTerra = pkgs.writeShellApplication {
    name = "codex-terra";
    runtimeInputs = [ codexModel ];
    text = ''exec codex-model terra "$@"'';
  };

  codexSol = pkgs.writeShellApplication {
    name = "codex-sol";
    runtimeInputs = [ codexModel ];
    text = ''exec codex-model sol --subagent-family terra "$@"'';
  };

  codexOgl = pkgs.writeShellApplication {
    name = "codex-ogl";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnugrep
      pkgs.og-local
      oglSecretgate
    ];
    text = builtins.readFile ../scripts/codex-ogl.sh;
  };

  codexTrustedProjects =
    paths:
    lib.genAttrs paths (_: {
      trust_level = "trusted";
    });

  maniProjectPathsFromFile =
    file:
    lib.filter (path: path != null) (
      map (
        line:
        let
          match = builtins.match "^[[:space:]]*path:[[:space:]]*([^[:space:]]+).*" line;
        in
        if match == null then null else builtins.head match
      ) (lib.splitString "\n" (builtins.readFile (../mani + "/${file}")))
    );

  maniYamlFiles = lib.attrNames (
    lib.filterAttrs (name: type: type == "regular" && lib.hasSuffix ".yaml" name) (
      builtins.readDir ../mani
    )
  );

  maniProjectPaths = lib.concatMap maniProjectPathsFromFile maniYamlFiles;

  expandManiProjectPath =
    path:
    if lib.hasPrefix "~/" path then
      "${config.home.homeDirectory}/${lib.removePrefix "~/" path}"
    else
      path;
in
{
  programs = {
    zsh.shellAliases = {
      cx = "codex";
      cxt = "codex-terra";
      cxs = "codex-sol";
    };

    codex = {
      enable = true;
      package = pkgs.llm-agents.codex;
      context = ../CONTEXT.md;
      skills = skills.codexSkills;
      enableMcpIntegration = true;
      settings = {
        approval_policy = "never";
        approvals_reviewer = "user";
        check_for_update_on_startup = false;
        model = "gpt-6-luna";
        model_reasoning_effort = "high";
        agents.default_subagent_model = "gpt-6-luna";
        notice.model_migrations = {
          "gpt-5.4" = "gpt-5.5";
        };

        tui = {
          status_line = [
            "model-with-reasoning"
            "project-name"
            "thread-name"
          ];

          keymap = {
            global.open_external_editor = "ctrl-e";
            editor = {
              delete_backward = "backspace";
              delete_backward_word = [
                "ctrl-backspace"
                "ctrl-h"
              ];
              move_line_start = [ "home" ];
              move_line_end = [ "end" ];
            };
          };

          model_availability_nux = {
            "gpt-5.5" = 4;
          };
        };

        projects = codexTrustedProjects (
          [
            "/etc/nixos"
            "/mnt/ha"
            "/mnt/turris"
            config.home.homeDirectory
          ]
          ++ map expandManiProjectPath maniProjectPaths
        );

        sandbox_mode = "danger-full-access";
        # daemon_auto_start stays at its default (on): TUIs attach to the
        # shared app-server daemon, so tmux-harness can follow their threads
        # and answer approvals.
        features = {
          remote_control = true;
        };
      };
    };

    resume.agents.codex = {
      kind = "codex";
      configDir = "${config.xdg.configHome}/codex";
    };
  };

  # Codex starts its shared app-server daemon from this pinned executable
  # (daemon_auto_start). Left to Codex, the pin names whatever store path
  # was current when it was set, which the garbage collector later
  # removes: then every `codex` start fails with "daemon executable not
  # found". Managed here, it follows the installed package on each
  # switch and keeps it alive.
  xdg.configFile."codex/packages/standalone/current/codex" = {
    source = "${config.programs.codex.package}/bin/codex";
    force = true;
  };

  home.packages = [
    codexSol
    codexTerra
    codexOgl
  ];
}
