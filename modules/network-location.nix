# Bumps a stamp file on every NetworkManager event, so zsh re-detects the
# network location before its next prompt instead of waiting for its
# periodic check (home-manager/cli/network-location).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.networking.location;
in
{
  options.networking.location = {
    stampOnNetworkChange =
      lib.mkEnableOption "bumping the network location stamp on NetworkManager events"
      // {
        default = config.networking.networkmanager.enable;
        defaultText = lib.literalExpression "config.networking.networkmanager.enable";
      };

    changeStamp = lib.mkOption {
      type = lib.types.str;
      default = "/run/network-location.stamp";
      description = "File whose mtime changes whenever the network changes.";
    };
  };

  config = lib.mkIf cfg.stampOnNetworkChange {
    networking.networkmanager.dispatcherScripts = [
      {
        type = "basic";
        source = pkgs.writeShellScript "network-location-stamp" ''
          exec ${lib.getExe' pkgs.coreutils "touch"} ${lib.escapeShellArg cfg.changeStamp}
        '';
      }
    ];
  };
}
