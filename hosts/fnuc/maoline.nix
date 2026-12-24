# maoline watches what the cloud providers do to the VMs. It runs as a user
# service with the user's own clouds.yaml and sends warnings and critical
# events to Signal through Home Assistant. The private host module adds the
# clouds to `services.maoline.settings`.
#
# Rules: when a watched VM looks copied or tampered with (a suspected
# clone, an untrusted snapshot, image or export), maoline holds its remote
# LUKS unlock on every host that unlocks it (luks-ssh-unlock hold), so a
# reboot does not hand the disk key to a possibly compromised machine.
# Only a person releases a hold (`luks-ssh-unlock release`).
#
# The dashboard is mao.<main domain>: nginx here (and on the load-balancer
# backends, services/http/maoline.nix) passes it to maoline, which signs
# people in with Kanidm itself (client maoline, group maoline-users).
{ config, inputs, ... }:
let
  port = 8722;
  luksPackage = config.services.luks-ssh-unlock.package;
  # The other hosts that send LUKS passphrases to the cloud VMs.
  unlockPeers = map (h: "${h}.${config.domains.netbird}") [ "lrz" ];
  osDomain = config.domains.main;
  host = "mao.${config.domains.main}";
in
{
  services.nginx.virtualHosts.${host} = {
    serverAliases = config.domains.meshHosts "mao";
    enableACME = true;
    forceSSL = true;
    locations."/" = {
      proxyPass = "http://127.0.0.1:${toString port}";
      recommendedProxySettings = true;
    };
    # OCI's push URL carries maoline's push token: keep it out of the log.
    locations."/push/" = {
      proxyPass = "http://127.0.0.1:${toString port}";
      recommendedProxySettings = true;
      extraConfig = "access_log off;";
    };
  };

  home-manager.users.${config.mainUser.username} =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      signal = pkgs.writeShellApplication {
        name = "maoline-signal";
        runtimeInputs = [
          pkgs.curl
          pkgs.jq
        ];
        text = ''
          token="$(< "${config.sops.secrets."home-assistant/token".path}")"
          jq -n --arg m "$(printf '**[MAOLINE | %s]**\n%s\n%s' \
            "$MAOLINE_SEVERITY" "$MAOLINE_SUMMARY" "$MAOLINE_KIND $MAOLINE_EVENT_ID")" \
            '{message: $m}' |
            curl -fsS -o /dev/null \
              -H @<(printf 'Authorization: Bearer %s\n' "$token") \
              -H 'Content-Type: application/json' --data @- \
              "''${HASS_SERVER:-http://10.5.1.1:8123}/api/services/notify/signal_me"
        '';
      };
      luksHold = pkgs.writeShellApplication {
        name = "maoline-luks-hold";
        runtimeInputs = [
          luksPackage
          pkgs.openssh
        ];
        text = ''
          target="$1"
          reason="$2"
          rc=0
          luks-ssh-unlock hold "$target" --reason "$reason" --by maoline || {
            echo "local hold of $target failed" >&2
            rc=1
          }
          peers=(${lib.escapeShellArgs unlockPeers})
          for peer in "''${peers[@]}"; do
            # shellcheck disable=SC2029 # quoted for the remote shell
            ssh -o BatchMode=yes -o ConnectTimeout=15 "$peer" \
              "luks-ssh-unlock hold $(printf '%q' "$target") --reason $(printf '%q' "$reason") --by maoline" || {
              echo "hold of $target on $peer failed" >&2
              rc=1
            }
          done
          exit "$rc"
        '';
      };
    in
    {
      imports = [ inputs.maoline.homeManagerModules.default ];

      services.maoline = {
        enable = true;
        settings = {
          # The OpenStack projects come from the private host module.
          web = {
            listen = "127.0.0.1:${toString port}";
            oidc = {
              issuer = "https://id.${osDomain}/oauth2/openid/maoline";
              client_id = "maoline";
              client_secret_file = config.sops.secrets."maoline/oidc-client-secret".path;
              redirect_url = "https://${host}/auth/callback";
              # The Kanidm client maps groups_name (short group names).
              scopes = [
                "openid"
                "profile"
                "email"
                "groups_name"
              ];
              allowed_groups = [ "maoline-users" ];
            };
          };
          notify = [
            {
              type = "command";
              command = [ (lib.getExe signal) ];
              min_severity = "warning";
            }
          ];
          # OCI Notifications post to /push/oci/<token> (tofu/maoline-push.tf
          # in the private repo): poll the OCI source at once.
          push.token_file = config.sops.secrets."maoline/push-token".path;
          rule = [
            {
              # The volume backup policy makes backups every night at 23:00
              # UTC and deletes the expired ones then and again around 03:00
              # UTC (seen 03:17-03:31), as Oracle itself: drop those, but
              # only around those times.
              name = "oci auto-backups";
              sources = [ "oci*" ];
              kinds = [ "audit.event" ];
              resources = [ "Auto-backup for *" ];
              actors = [ "Oracle (no principal)" ];
              hours = [
                "22:45-01:00"
                "03:00-04:00"
              ];
              timezone = "UTC";
              actions = [ { type = "ignore"; } ];
            }
            {
              # Oracle also reads the oldest backup around noon and deletes
              # expired ones late: harmless at any time, unlike a new backup.
              name = "oci auto-backup upkeep";
              sources = [ "oci*" ];
              kinds = [ "audit.event" ];
              events = [
                "GetVolumeBackup"
                "DeleteVolumeBackup"
              ];
              resources = [ "Auto-backup for *" ];
              actors = [ "Oracle (no principal)" ];
              actions = [ { type = "ignore"; } ];
            }
            {
              # What follows a console request, which is reported itself
              # unless it is one of mine: logged, no message.
              name = "oci console follow-ups";
              sources = [ "oci*" ];
              kinds = [ "audit.event" ];
              events = [
                "CreateInstanceConsoleConnection"
                "DeleteInstanceConsoleConnection"
              ];
              actors = [ "Oracle (no principal)" ];
              actions = [ { type = "silence"; } ];
            }
            {
              name = "oci console connected";
              sources = [ "oci*" ];
              kinds = [ "audit.event" ];
              events = [ "InstanceConsoleConnected" ];
              actions = [ { type = "silence"; } ];
            }
            {
              name = "suspected compromise: hold the LUKS unlock";
              sources = [
                "openstack*"
                "oci*"
                "guest"
              ];
              kinds = [
                "guest.clone_suspected"
                "volume.snapshot_created"
                "volume.attachment_changed"
                "instance.action"
                "audit.event"
              ];
              min_severity = "critical";
              in_maintenance = false;
              trusted_actor = false;
              actions = [
                {
                  type = "command";
                  command = [
                    (lib.getExe luksHold)
                    "{resource_name}"
                    "maoline: {kind} ({id})"
                  ];
                  timeout_seconds = 120;
                }
              ];
            }
          ];
        };
      };

      # Start after the user's secrets exist, or the first start after a
      # new secret fails (and only the restart 30 s later works).
      systemd.user.services.maoline.Unit = {
        After = [ "sops-nix.service" ];
        Wants = [ "sops-nix.service" ];
      };

      sops.secrets = {
        "home-assistant/token" = {
          mode = "0600";
          sopsFile = config.host.sopsFile;
        };
        "maoline/oidc-client-secret" = {
          mode = "0600";
          sopsFile = config.host.sopsFile;
        };
        "maoline/push-token" = {
          mode = "0600";
          sopsFile = config.host.sopsFile;
        };
      };
    };
}
