# Where each agent keeps its conversations. `resume` and the Chat View's Resume
# sheet (both tmux-harness) find them there: ./tmux-harnessd.nix writes the
# directories into its config.toml, next to the commands from
# ../cli/agents.nix.
{ lib, ... }:
{
  options.programs.resume.agents = lib.mkOption {
    default = { };
    description = "Session directories per agent id of home-manager/cli/agents.nix.";
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          kind = lib.mkOption {
            description = "Session format to scan.";
            type = lib.types.enum [
              "claude"
              "codex"
              "agy"
              "opencode"
            ];
          };
          configDir = lib.mkOption {
            description = "Agent configuration directory containing its sessions.";
            type = lib.types.str;
          };
        };
      }
    );
  };
}
