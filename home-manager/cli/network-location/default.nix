# network-location: tells whether this machine is at home, for ssh `Match
# exec`, the ssh smart proxy and zsh ($NETWORK_LOCATION). The same detector
# runs on NixOS hosts and on the TermuxPP phones (pkgs/local/network-location):
# a static binary that answers in a few milliseconds, so ssh does not wait.
#
# zsh re-detects in the background before a prompt when the last check is a
# minute old, or right away when NetworkManager reported a change
# (modules/network-location.nix touches the stamp file).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.networkLocation;
  inherit (config.networking) homeLan;

  settings = {
    default = "external";
    locations = [
      {
        name = "home";
        prefixes =
          lib.optional (homeLan.cidr6 != null) { cidr = homeLan.cidr6; }
          ++ lib.optional (homeLan.cidr != null) (
            {
              inherit (homeLan) cidr;
            }
            // lib.optionalAttrs (homeLan.gateway != null) {
              # Private IPv4 ranges collide with other networks; the router
              # answers this record only on the home LAN.
              dns = {
                server = homeLan.gateway;
                name = "location";
                expect = "home";
              };
            }
          );
      }
    ];
  };
in
{
  options.programs.networkLocation = {
    enable = lib.mkEnableOption "network location detection" // {
      default = homeLan.cidr != null || homeLan.cidr6 != null;
      defaultText = lib.literalExpression "networking.homeLan.cidr != null || networking.homeLan.cidr6 != null";
    };

    package = lib.mkPackageOption pkgs "network-location" { };

    changeStamp = lib.mkOption {
      type = lib.types.str;
      default = "/run/network-location.stamp";
      description = "File whose mtime the system bumps on network changes.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ cfg.package ];
    xdg.configFile."network-location/config.json".source =
      (pkgs.formats.json { }).generate "network-location.json"
        settings;

    # ssh runs `Match exec` and ProxyCommand helpers with whatever PATH its
    # caller has (virt-manager, ...): give them a fixed path.
    xdg.configFile."ssh/bin/network-location".source = lib.getExe cfg.package;

    programs.zsh.initContent = lib.mkOrder 1650 ''
      # $NETWORK_LOCATION: set asynchronously (zle -F), so detection never
      # delays a prompt. NO_LOCATION_UPDATE keeps a static value.
      typeset -gi _network_location_checked=0 _network_location_stamp=0
      network-location::refresh() {
        [[ -o zle && -z "''${NO_LOCATION_UPDATE:-}" ]] || return 0
        [[ -n "''${_network_location_fd:-}" ]] && return 0
        exec {_network_location_fd}< <(${lib.getExe cfg.package} 2>/dev/null)
        _network_location_checked=$EPOCHSECONDS
        zle -F "$_network_location_fd" network-location::_result
      }
      network-location::_result() {
        local fd=$1 location
        read -r -u "$fd" location
        zle -F "$fd"
        exec {fd}<&-
        unset _network_location_fd
        [[ -n "$location" ]] && export NETWORK_LOCATION="$location"
      }
      network-location::_precmd() {
        local -a mtime
        zstat -A mtime +mtime -- ${lib.escapeShellArg cfg.changeStamp} 2>/dev/null
        if (( ''${mtime[1]:-0} != _network_location_stamp ))
        then
          _network_location_stamp=''${mtime[1]:-0}
          network-location::refresh
        elif (( EPOCHSECONDS - _network_location_checked >= 60 ))
        then
          network-location::refresh
        fi
      }
      if [[ -o interactive && -z "''${NO_LOCATION_UPDATE:-}" ]]
      then
        zmodload zsh/datetime
        zmodload -F zsh/stat b:zstat
        autoload -Uz add-zsh-hook
        add-zsh-hook precmd network-location::_precmd
      fi
    '';
  };
}
