{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.services.restic) checkin;
  monarchPing = lib.getExe inputs.monarch.packages.${pkgs.stdenv.hostPlatform.system}.monarch-ping;
  # Monarch check-in pings, only where Monit does not watch the backups (the
  # laptops; servers have the "restic backup status" check). The result
  # ping also uploads the host's platform (OS, kernel, memory) to Monarch.
  ping =
    args: message:
    lib.optionalString checkin.enable ''
      echo "${message} (nix restic-main)" | ${monarchPing} \
        --url-file ${config.sops.secrets."restic/checkin-url".path} \
        ${args} --body-file - || true
    '';
in
{
  options.services.restic.checkin.enable = lib.mkEnableOption ''
    Monarch check-in pings of the main backup (its URL in the host secret
    restic/checkin-url; create it with `monarchctl checkin create`)'';

  config = lib.mkIf (!config.hardware.cattle) {
    sops.secrets = {
      "restic/env" = config.sops.mkHostSecret {
      };
      "restic/password" = config.sops.mkHostSecret {
      };
      "restic/repository" = config.sops.mkHostSecret {
      };
      "restic/checkin-url" = lib.mkIf checkin.enable (config.sops.mkHostSecret { });
    };

    environment.systemPackages = [ pkgs.restic ];

    services.restic.backups.main = {
      environmentFile = config.sops.secrets."restic/env".path;
      passwordFile = config.sops.secrets."restic/password".path;
      repositoryFile = config.sops.secrets."restic/repository".path;

      paths = [ "/etc/nixos" ];

      timerConfig = {
        OnCalendar = "12:30:00";
        Persistent = true;
      };
      pruneOpts = [
        "--keep-last 5"
        "--keep-within 14d"
        "--keep-daily 1"
        "--keep-weekly 1"
        "--keep-monthly 1"
        "--keep-yearly 10"
        "--keep-tag keep"
      ];
      initialize = true;
      createWrapper = true;
      exclude = [ "/var/lib/containers" ];
      backupCleanupCommand = ''
        # Check if the repo is locked
        # https://forum.restic.net/t/detecting-stale-locks/1889/8
        if ! ${pkgs.restic}/bin/restic list keys
        then
          echo "List keys failed, repo is probably locked." >&2
          ${ping "--fail" "Backup failed: repo locked?"}
          exit 1
        fi

        # Check if there was a backup today
        TODAY=$(${pkgs.coreutils}/bin/date -I)
        if ! ${pkgs.restic}/bin/restic snapshots --json | \
           ${pkgs.jq}/bin/jq -er --arg today "$TODAY" '
            .[] | select(.time | startswith($today))
          ' >/dev/null
        then
          echo "No backup on $TODAY." >&2
          ${ping "--fail" "Backup failed: no backup on $TODAY"}
          exit 1
        fi

        # Backup successful
        ${pkgs.coreutils}/bin/mkdir -p /var/lib/restic
        ${pkgs.coreutils}/bin/date +%s > /var/lib/restic/last-backup

        ${ping "--meta" "Backup successful"}
      '';
    };
  };
}
