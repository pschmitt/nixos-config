# Skill trees for the AI clients: our own skills, the upstream sets and what
# other modules add through dotfiles.aiSkills.extraSources.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  upstreamSkills = import ../upstream-skills.nix {
    androidSkills = pkgs.android-skills;
    inherit (pkgs) fetchFromGitHub todoist-cli;
    inherit (pkgs.llm-agents) terminal-browser;
  };

  # Keep the skill-improvement instruction in one file and add it to our
  # public and private skills while assembling the shared skill tree. CKS
  # skills carry their own guidance from git.wiit.one.
  withSkillImprovementFooter =
    source:
    pkgs.runCommand "skills-with-improvement-footer" { } ''
      mkdir -p "$out"
      cp -rL ${source}/. "$out"/
      chmod -R u+w "$out"
      for skill_dir in "$out"/*; do
        [ -d "$skill_dir" ] || continue
        skill_name="''${skill_dir##*/}"
        case "$skill_name" in
          cks-*) continue ;;
        esac
        skill_file="$skill_dir/SKILL.md"
        [ -f "$skill_file" ] || continue
        cat ${../skill-footer.md} >> "$skill_file"
      done
    '';

  skillSources = [
    (withSkillImprovementFooter ../skills)
  ]
  ++ upstreamSkills
  ++ map withSkillImprovementFooter config.dotfiles.aiSkills.extraSources;
in
{
  # Merge local skills with the upstream n8n skill set so all AI tools get both.
  # toString coerces the derivation to its store-path string, which the skills
  # option type accepts (it rejects raw derivations as it matches the attrsOf branch).
  allSkills = toString (
    pkgs.symlinkJoin {
      name = "ai-skills";
      paths = skillSources;
    }
  );

  # Codex does not appear to discover skills reliably when the top-level skill
  # directories are symlinks. Materialize a real directory tree for Codex while
  # keeping the shared symlinkJoin for the other AI clients.
  # A skill folder in several sources is merged like symlinkJoin does it: the
  # first source wins per file (store copies are read-only, hence the chmod).
  codexSkills = toString (
    pkgs.runCommand "codex-skills" { } ''
      mkdir -p "$out"
      ${lib.concatMapStringsSep "\n" (
        path: "cp -rLn ${path}/. \"$out\"/ && chmod -R u+w \"$out\""
      ) skillSources}
      # Upstream skill collections include root-level README indexes. Codex
      # treats files in the skills root as skill candidates and warns when
      # those indexes lack the SKILL.md frontmatter.
      rm -f "$out/README.md"
    ''
  );
}
