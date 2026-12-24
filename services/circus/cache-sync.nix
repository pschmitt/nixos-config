{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  circus = config.services.circus;
  niks3 =
    inputs.nixos-config-private.inputs.niks3.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  # The queue-runner replaces S3 narinfos with the server's local route; once
  # GC drops a path there, Circus answers 404 for it. Copy those paths to
  # Niks3 first, so consumers can still substitute them (circus-extras
  # circus_extras/cache_sync.py).
  config = lib.mkIf (circus.enable && circus.s3Upload.enable && circus.effects.enable) {
    systemd.services.circus-cache-sync = {
      description = "Copy Circus outputs served only from this store to Niks3";
      after = [
        "network-online.target"
        "postgresql.service"
      ];
      wants = [ "network-online.target" ];
      path = [ config.nix.package ];
      serviceConfig = {
        Type = "oneshot";
        # Peer authentication as the queue-runner's database role.
        User = "circus";
        Group = "circus";
        LoadCredential = [ "secrets:${config.sops.secrets."circus/effects-secrets".path}" ];
        RuntimeDirectory = "circus-cache-sync";
        RuntimeDirectoryMode = "0700";
        UMask = "0077";
        TimeoutStartSec = "6h";
        Nice = 10;
        # The first run peaked at 33 GB, mostly page cache from reading NARs;
        # reclaim it instead of crowding out the evaluator.
        MemoryHigh = "4G";
        ExecStart = lib.escapeShellArgs [
          (lib.getExe' config.services.circus-extras.package "circus-cache-sync")
          "--psql"
          (lib.getExe' config.services.postgresql.package "psql")
          "--niks3"
          (lib.getExe niks3)
          "--secrets-file"
          "%d/secrets"
          # The cache only our own machines and Circus may write.
          "--secret-name"
          "niks3-trusted-publisher"
          "--runtime-dir"
          "/run/circus-cache-sync"
        ];
      };
    };
    # Well inside Circus's 6-hour GC cycle and the daily nix-gc.
    systemd.timers.circus-cache-sync = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "15min";
        OnUnitInactiveSec = "2h";
      };
    };
  };
}
