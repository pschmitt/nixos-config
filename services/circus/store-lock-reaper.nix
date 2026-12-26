# circus-agent can abandon a `nix-daemon --stdio` session half-way through a
# transfer; the daemon worker then holds a store path lock forever and every
# other Nix process needing that path hangs silently (nixos-upgrade on
# rofl-15, 2026-12-02; two builds on a pool worker, 2026-12-26). End such
# sessions once they have made no progress for 15 minutes.
#
# For every host with a circus-agent: the persistent agents (./agent.nix) and
# the pool images (hosts/rworker-circus).
{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  extras = inputs.circus-extras.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  systemd = {
    services.circus-store-lock-reaper = {
      description = "End stalled circus-agent Nix sessions that hold store locks";
      serviceConfig = {
        Type = "oneshot";
        StateDirectory = "circus-store-lock-reaper";
        TimeoutStartSec = "1min";
        ExecStart = lib.escapeShellArgs [
          (lib.getExe' extras "circus-store-lock-reaper")
          "--user"
          "circus-agent"
          "--stale-minutes"
          "15"
          "--state-file"
          "/var/lib/circus-store-lock-reaper/state.json"
        ];
      };
    };
    timers.circus-store-lock-reaper = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "5min";
        OnUnitInactiveSec = "2min";
      };
    };
  };
}
