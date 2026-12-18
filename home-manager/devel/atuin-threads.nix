# Agent side of atuin threads (home-manager/cli/zsh/atuin.nix turns capture
# on). The atuin daemon reads exactly one Claude Code config dir
# ($CLAUDE_CONFIG_DIR) and watches its projects/ for new turns, so every
# other Claude config dir (claude-work, claude-auto) shares that projects/
# tree through a symlink. Side effect: /resume and per-project auto-memory
# are shared across the accounts.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  claudeDir = config.programs.claude-code.configDir;
  codexDir = config.programs.resume.agents.codex.configDir;

  extraClaudeDirs = lib.remove claudeDir (
    lib.unique (
      map (agent: agent.configDir) (
        lib.filter (agent: agent.kind == "claude") (lib.attrValues config.programs.resume.agents)
      )
      ++ [ "${config.xdg.configHome}/claude-auto" ]
    )
  );

  claudeShareProjects = pkgs.writeShellApplication {
    name = "claude-share-projects";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.gawk
      pkgs.diffutils
    ];
    text = builtins.readFile ./scripts/claude-share-projects.sh;
  };
in
{
  systemd.user.services.atuin-daemon.Service.Environment = [
    "CLAUDE_CONFIG_DIR=${claudeDir}"
    "CODEX_HOME=${codexDir}"
  ];

  home.activation.claudeShareProjects = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${lib.getExe claudeShareProjects} ${
      lib.escapeShellArgs ([ "${claudeDir}/projects" ] ++ extraClaudeDirs)
    }
  '';
}
