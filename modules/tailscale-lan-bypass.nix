# tailscaled installs accepted subnet routes into table 52, which is consulted
# before the main table. On a network the subnet router also advertises, that
# sends directly attached traffic through the tunnel. A NetworkManager
# dispatcher keeps a `to <subnet> lookup main` rule in place while the subnet
# is attached. Attachment is judged by prefix alone: a foreign network using
# the same prefix also gets the rule, so home hosts are not reachable through
# Tailscale there (without it, that network's own gateway and DNS would be).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.tailscale.lanBypass;

  script = pkgs.writeShellApplication {
    name = "tailscale-lan-bypass";
    runtimeInputs = [
      pkgs.iproute2
      pkgs.jq
    ];
    text = builtins.readFile ./scripts/tailscale-lan-bypass.sh;
  };
in
{
  options.services.tailscale.lanBypass = {
    enable = lib.mkEnableOption "preferring directly attached subnets over accepted Tailscale routes";

    subnets = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = lib.filter (net: net != null) [
        config.networking.homeLan.cidr
        config.networking.homeLan.cidr6
      ];
      defaultText = lib.literalExpression "[ config.networking.homeLan.cidr config.networking.homeLan.cidr6 ]";
      description = "IPv4 and IPv6 subnets to reach directly while a local interface is attached to them.";
    };

    priority = lib.mkOption {
      type = lib.types.int;
      default = 100;
      description = ''
        Rule priority. Must be lower than tailscaled's (5270) and NetBird's
        (110) rules. While Mullvad is connected its firewall blocks the LAN
        unless local network sharing is on, with or without this rule.
      '';
    };
  };

  config = lib.mkIf (cfg.enable && cfg.subnets != [ ]) {
    networking.networkmanager.dispatcherScripts = [
      {
        type = "basic";
        source = pkgs.writeShellScript "tailscale-lan-bypass-dispatch" ''
          exec ${lib.getExe script} ${toString cfg.priority} ${lib.escapeShellArgs cfg.subnets}
        '';
      }
    ];
  };
}
