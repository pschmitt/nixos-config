{ pkgs, ... }:
{
  environment.systemPackages = [ pkgs.rustdesk ];

  # Background service for unattended access (public RustDesk servers).
  systemd.services.rustdesk = {
    description = "RustDesk remote desktop service";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    # rustdesk shells out to loginctl, ps etc. to find the active session.
    path = with pkgs; [
      "/run/wrappers"
      bash
      coreutils
      procps
      systemd
      util-linux
    ];
    serviceConfig = {
      ExecStart = "${pkgs.rustdesk}/bin/rustdesk --service";
      Restart = "on-failure";
      RestartSec = 5;
      KillMode = "mixed";
    };
  };
}
