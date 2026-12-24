# Hermes Agent, split by concern under ./hermes. Values that several parts need
# come from the plain imports common.nix, packages.nix and mcp-lib.nix there.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  args = {
    inherit
      config
      inputs
      lib
      pkgs
      ;
  };
in
{
  imports = [
    inputs.hermes-agent.nixosModules.default
    ../modules/hermes-routing.nix
  ];

  # Merged here instead of listed in `imports`: nested imports are collected
  # later, which would move their entries in host-wide lists (tmpfiles rules,
  # firewall rules). The order of the parts is the order of those entries.
  config = lib.mkMerge (
    map (part: import part args) [
      ./hermes/scans.nix
      ./hermes/ops.nix
      ./hermes/agent.nix
      ./hermes/mcp.nix
      ./hermes/profiles.nix
      ./hermes/secrets.nix
      ./hermes/signal.nix
      ./hermes/web.nix
    ]
  );
}
