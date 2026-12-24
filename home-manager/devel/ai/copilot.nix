# GitHub Copilot CLI.
{ pkgs, skills, ... }:
{
  programs.github-copilot-cli = {
    enable = true;
    # FIXME: Return to nixpkgs-unstable when its Copilot CLI binary works
    # on our build hosts; pinned master currently provides working 1.0.98.
    package = pkgs.master.github-copilot-cli;
    skills = skills.allSkills;
    context = ../CONTEXT.md;
    enableMcpIntegration = true;
  };
}
