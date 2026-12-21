# tailscaled installs accepted subnet routes into table 52, which is consulted
# before the main table. On a network the subnet router also advertises, that
# sends directly attached traffic through the tunnel. A NetworkManager
# dispatcher keeps a `to <subnet> lookup main` rule in place while the subnet
# is attached.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.tailscale.lanBypass;
  mullvad = config.services.mullvad-vpn;

  script = pkgs.writeShellApplication {
    name = "tailscale-lan-bypass";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.iproute2
    ];
    text = builtins.readFile ./scripts/tailscale-lan-bypass.sh;
  };
in
{
  options.services.tailscale.lanBypass = {
    enable = lib.mkEnableOption "preferring directly attached subnets over accepted Tailscale routes";

    subnets = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = lib.optional (config.networking.homeLan.cidr != null) config.networking.homeLan.cidr;
      defaultText = lib.literalExpression "[ config.networking.homeLan.cidr ]";
      description = "Subnets to reach directly while a local interface is attached to them.";
    };

    priority = lib.mkOption {
      type = lib.types.int;
      default = 100;
      description = ''
        Rule priority. Must be lower than tailscaled's (5270) and Mullvad's
        (110) rules.
      '';
    };

    leaveToMullvad = lib.mkOption {
      type = lib.types.bool;
      default = mullvad.enable;
      defaultText = lib.literalExpression "config.services.mullvad-vpn.enable";
      description = ''
        Do not bypass while Mullvad is connected: its firewall blocks the LAN
        unless local network sharing is on, so the Tailscale route is kept as
        a fallback.
      '';
    };
  };

  config = lib.mkIf (cfg.enable && cfg.subnets != [ ]) {
    networking.networkmanager.dispatcherScripts = [
      {
        type = "basic";
        source = pkgs.writeShellScript "tailscale-lan-bypass-dispatch" ''
          ${lib.optionalString cfg.leaveToMullvad "export MULLVAD_BIN=${lib.getExe' mullvad.package "mullvad"}"}
          exec ${lib.getExe script} ${toString cfg.priority} ${lib.escapeShellArgs cfg.subnets}
        '';
      }
    ];
  };
}
