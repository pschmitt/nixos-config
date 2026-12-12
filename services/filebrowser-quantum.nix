{ config, pkgs, ... }:
let
  port = 28170;
  externalUrl = "https://files.${config.domains.main}";
  issuer = "${config.services.kanidm.server.settings.origin}/oauth2/openid/filebrowser-quantum";
  adminUsername = config.mainUser.username;
  stateDir = "/var/lib/filebrowser-quantum";
in
{
  sops.secrets = {
    "filebrowser-quantum/admin-password" = config.sops.mkHostSecret {
      owner = "syncthing";
      mode = "0400";
    };
    "filebrowser-quantum/oidc-client-secret" = config.sops.mkHostSecret {
      owner = "syncthing";
      group = "kanidm";
      mode = "0440";
    };
  };

  services.kanidm.provision = {
    groups.filebrowser-admin.members = [ adminUsername ];
    systems.oauth2.filebrowser-quantum = {
      displayName = "FileBrowser Quantum";
      imageFile = pkgs.fetchurl {
        url = "https://raw.githubusercontent.com/gtsteffaniak/filebrowser/27e618070dea6984690833905e7b35188b5309d7/frontend/public/img/icons/favicon.svg";
        hash = "sha256-BPyW1T3qQsqWUfLIR30bxPxZo0fpTYdYHoC8/NUuBWk=";
      };
      originUrl = "${externalUrl}/api/auth/oidc/callback";
      originLanding = externalUrl;
      basicSecretFile = config.sops.secrets."filebrowser-quantum/oidc-client-secret".path;
      allowInsecureClientDisablePkce = true;
      preferShortUsername = true;
      # Owner only, like every client without its own group (kanidm/default.nix).
      scopeMaps.admins = [
        "openid"
        "email"
        "profile"
        "groups_name"
      ];
    };
  };

  # Rendered outside the Nix store (unlike pkgs.writeText) so the secrets
  # below are substituted with their real values only at activation time on
  # the target host.
  sops.templates."filebrowser-quantum/config.yaml" = {
    content = ''
      server:
        # FileBrowser Quantum 2.0 keeps its state in SQLite and refuses the
        # 1.x string form of server.database. The 1.x BoltDB file was
        # migrated into this one on 2026-11-21 (migrateFrom since removed).
        database:
          path: "${stateDir}/filebrowser-v2.sqlite"
        cacheDir: "${stateDir}/cache"
        sources:
          # One source over the whole synced tree (Documents/Music/Pictures/
          # Backups all live under here) rather than one entry per folder.
          - path: "/srv/syncthing"
            name: "Syncthing"
            config:
              # Read-only by default (view + download only). In 2.0 the file
              # permissions live on the source; userDefaults below only
              # holds account-level ones. Being in Kanidm's
              # "filebrowser-admin" group makes an account admin, which is
              # separate from these: an admin still needs modify/create/
              # delete granted explicitly (Settings > Users) to write.
              defaultPermissions:
                view: true
                download: true
                modify: false
                create: false
                delete: false
      userDefaults:
        account:
          permissions:
            share: false
      http:
        listen: "127.0.0.1"
        port: ${toString port}
        externalUrl: "${externalUrl}"
        # OIDC redirect/callback URLs must come out https:// behind nginx.
        trustProxyHeaders: true
      auth:
        # Set on every boot (backend/cmd/user.go: any existing user matching
        # adminUsername gets promoted to admin and its password reset to
        # adminPassword). Logging in via OIDC as this same username
        # resolves to this same admin account -- and adminGroup below does
        # the same for anyone in the dedicated Kanidm group.
        adminUsername: "${adminUsername}"
        adminPassword: "${config.sops.placeholder."filebrowser-quantum/admin-password"}"
        methods:
          password:
            # adminUsername/adminPassword above are still used to bootstrap
            # and keep the admin account in sync on every boot regardless;
            # this only disables the local password *login* method, since
            # OIDC is the only supported way in.
            enabled: false
            signup: false
          oidc:
            # FileBrowser Quantum handles Kanidm sign-in itself. Public
            # share links under /public/ keep their application access rules.
            enabled: true
            adminGroup: "filebrowser-admin"
            clientId: "filebrowser-quantum"
            clientSecret: "${config.sops.placeholder."filebrowser-quantum/oidc-client-secret"}"
            issuerUrl: "${issuer}"
            scopes: "openid email profile groups_name"
    '';
    owner = "syncthing";
    group = "syncthing";
    mode = "0400";
    restartUnits = [ "filebrowser-quantum.service" ];
  };

  systemd.services.filebrowser-quantum = {
    description = "FileBrowser Quantum";
    documentation = [ "https://github.com/gtsteffaniak/filebrowser" ];
    after = [
      "network.target"
      "kanidm.service"
    ];
    wants = [ "kanidm.service" ];
    wantedBy = [ "multi-user.target" ];

    serviceConfig = {
      Type = "simple";
      # Runs as the syncthing user/group so it shares read-write ownership of
      # the synced tree without touching that module's directory perms.
      User = "syncthing";
      Group = "syncthing";
      # FileBrowser Quantum's -c flag also scans its config file's directory
      # for extra yaml files to merge, which needs list (r), not just
      # traversal (x), on /run/secrets/rendered/filebrowser-quantum -- that
      # directory only grants "other" execute, so join its owning group.
      SupplementaryGroups = [ "keys" ];
      StateDirectory = "filebrowser-quantum";
      # The SQLite files are created 0644 and hold password hashes and the
      # auth signing key: keep the directory private to the service user.
      StateDirectoryMode = "0700";
      WorkingDirectory = stateDir;
      ExecStart = "${pkgs.filebrowser-quantum}/bin/filebrowser-quantum -c ${
        config.sops.templates."filebrowser-quantum/config.yaml".path
      }";
      Restart = "on-failure";
      RestartSec = 10;
    };
  };

  services.containerServices.services.filebrowser-quantum = {
    inherit port;
    hosts = [ "files.${config.domains.main}" ];
    monitoring = {
      path = "/api/health";
      restart.systemdUnit = "filebrowser-quantum.service";
    };
  };
}
