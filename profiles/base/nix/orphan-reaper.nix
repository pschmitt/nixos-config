# Kill nix-daemon workers whose client is gone (scripts/nix-orphan-reaper.sh).
# A stuck worker survives daemon restarts (KillMode=process) and keeps its
# store path locks, so later builds needing those paths hang until their
# timeout. On 2026-12-05 one such worker on a Circus agent had blocked every
# NixOS system build there for hours.
{ lib, pkgs, ... }:
let
  reaper = pkgs.writeShellApplication {
    name = "nix-orphan-reaper";
    runtimeInputs = with pkgs; [
      coreutils
      procps
    ];
    text = builtins.readFile ./scripts/nix-orphan-reaper.sh;
  };
in
{
  environment.systemPackages = [ reaper ];

  systemd = {
    services.nix-orphan-reaper = {
      description = "Kill nix-daemon workers whose client is gone";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe reaper;
      };
    };

    timers.nix-orphan-reaper = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "15min";
        OnUnitActiveSec = "15min";
        RandomizedDelaySec = "2min";
      };
    };
  };
}
