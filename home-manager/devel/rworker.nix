# rworker, the client for ad-hoc build workers (github:pschmitt/rworker):
# its Home Manager module, with this flake's nixpkgs build of the package.
# The client has no default control host; it is set here.
{ inputs, pkgs, ... }:
{
  imports = [ inputs.rworker.homeModules.default ];

  programs.rworker = {
    enable = true;
    package = pkgs.rworker;
    controlHost = "rofl-10";
    aliases = [ "rk" ];
    agentLooks.agents = import ../cli/agent-looks.nix;
  };
}
