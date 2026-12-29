# The web console of the rworker control host (configured in the private
# repository) shows agents as everything else does.
{
  services.rworker.web.agentLooks.agents = import ../../home-manager/cli/agent-looks.nix;
}
