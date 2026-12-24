# Values more than one of the Hermes modules needs. Not a module: import it as
# `import ./common.nix { inherit config; }`.
{ config }:
rec {
  signalCliPort = 8712;
  ghConfigRoot = "${config.services.hermes-agent.stateDir}/.config/gh";
  hermesNixFlakeDir = "${config.services.hermes-agent.workingDirectory}/nixos-config";

  # The latest Scan-button scan, for Anika's profile to send on. Syncthing
  # brings the scans from fnuc into Documents, which Hermes cannot read:
  # hermes-scans-inbox copies the ones newer than 4 hours into scansInbox,
  # and the MCP server offers the newest of those.
  scansSource = "${config.services.syncthing.managed.folders.documents.dir}/Incoming/local";
  scansInbox = "/var/lib/hermes-scans-inbox";
  scansMaxAgeHours = 4;
}
