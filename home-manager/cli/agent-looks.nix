# How the coding agents of ./agents.nix look, as the `agentLooks.agents` of
# rworker (../devel/rworker.nix, hosts/rofl-10/rworker.nix) and browser-daemon
# (services/headless-browsers/browser-daemon.nix) take it.
map (
  agent:
  {
    inherit (agent) id label icon;
    color = "#${agent.color}";
  }
  // (if agent ? kind then { inherit (agent) kind; } else { })
) (builtins.filter (agent: agent ? color) (import ./agents.nix))
