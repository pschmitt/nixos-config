# Home Manager wrapper around modules/syncthing/resource-limits.nix for the
# user syncthing.service.
{ config, lib, ... }:
let
  rl = import ../resource-limits.nix { inherit lib; };
  cfg = config.services.syncthing.resourceLimits;
in
{
  options.services.syncthing.resourceLimits = rl.mkOptions {
    # Unprivileged user units cannot always set "idle"; best-effort/7 works everywhere.
    defaultIoSchedulingClass = "best-effort";
    defaultIoSchedulingPriority = 7;
  };

  config = lib.mkIf cfg.enable {
    services.syncthing.settings.options = rl.optionsAttrs cfg;
    systemd.user.services.syncthing.Service = rl.serviceConfig cfg;
  };
}
