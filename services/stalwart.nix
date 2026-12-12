# NOTE: Use the upstream services.stalwart module for the account, tmpfiles,
# hardening, and systemd service. Its generated TOML is for pkgs.stalwart
# 0.15.x, while this host's existing database is served by pkgs.stalwart_0_16
# and requires the upstream JSON datastore bootstrap.
{
  config,
  lib,
  pkgs,
  stalwartProvisioningPlan,
  ...
}:
let
  mainDomain = config.domains.main;
  mailHost = "mail.${mainDomain}";
  dkimSelector = "mail";
  dataDir = "/mnt/data/srv/stalwart/data";
  stalwartListeners = {
    http = {
      bind = [
        "0.0.0.0:8080"
        "[::]:8080"
      ];
      protocol = "http";
    };
    smtp = {
      bind = [
        "0.0.0.0:25"
        "[::]:25"
      ];
      protocol = "smtp";
    };
    submission = {
      bind = [
        "0.0.0.0:587"
        "[::]:587"
      ];
      protocol = "smtp";
    };
    smtps = {
      bind = [
        "0.0.0.0:465"
        "[::]:465"
      ];
      protocol = "smtp";
    };
    imap = {
      bind = [
        "0.0.0.0:143"
        "[::]:143"
      ];
      protocol = "imap";
    };
    imaps = {
      bind = [
        "0.0.0.0:993"
        "[::]:993"
      ];
      protocol = "imap";
    };
    sieve = {
      bind = [
        "0.0.0.0:4190"
        "[::]:4190"
      ];
      protocol = "manageSieve";
    };
  };
  listenerPort =
    name:
    let
      listener = builtins.getAttr name config.services.stalwart.settings.server.listener;
      address = builtins.head listener.bind;
    in
    lib.toInt (lib.last (lib.splitString ":" address));
  mailPortChecks = [
    {
      name = "smtp";
      listener = "smtp";
    }
    {
      name = "submission";
      listener = "submission";
    }
    {
      name = "smtps";
      listener = "smtps";
      protocol = "smtps";
      tls = true;
    }
    {
      name = "imap";
      listener = "imap";
      protocol = "imap";
    }
    {
      name = "imaps";
      listener = "imaps";
      protocol = "imaps";
      tls = true;
    }
    {
      name = "sieve";
      listener = "sieve";
    }
  ];
  mailGroups = [
    "mail"
    "services"
  ];
  mkMailPortCheck =
    {
      name,
      listener,
      protocol ? null,
      tls ? false,
    }:
    lib.nameValuePair "stalwart-${name}" {
      type = "host";
      address = "127.0.0.1";
      group = mailGroups;
      dependsOn = [ "stalwart" ];
      conditions = lib.concatLines (
        [
          "if failed"
          "  port ${toString (listenerPort listener)}"
        ]
        ++ lib.optional (protocol != null) "  protocol ${protocol}"
        ++ [ "  with timeout 15 seconds" ]
        ++ lib.optional tls "  and certificate valid for 5 days"
        ++ [
          "  for 3 cycles"
          "then alert"
        ]
      );
    };
  mailHealthCheck = pkgs.writeShellApplication {
    name = "stalwart-mail-health";
    runtimeInputs = [
      pkgs.dnsutils
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.openssl
      pkgs.systemd
    ];
    text = builtins.readFile ./scripts/stalwart-mail-health.sh;
  };
  dnsReconcile = pkgs.writeShellApplication {
    name = "stalwart-dns-reconcile";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.stalwart-cli
    ];
    text = builtins.readFile ./scripts/stalwart-dns-reconcile.sh;
  };
  # Mail passwords are not part of the provisioning plan. The admin pipes
  # them in from the private repository: `just mail-sync`.
  mailPasswordSync = pkgs.writeShellApplication {
    name = "stalwart-mail-password-sync";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
      pkgs.stalwart-cli
    ];
    text = ''
      user_file=${config.sops.secrets."stalwart/provisioning-username".path}
      password_file=${config.sops.secrets."stalwart/provisioning-password".path}
      mail_host=${mailHost}
    ''
    + builtins.readFile ./scripts/stalwart-mail-password-sync.sh;
  };
  provisioningSecret = config.sops.mkHostSecret {
    mode = "0400";
    restartUnits = [ "stalwart-provision.service" ];
  };
  provisioningSecretNames = [
    "dns-provider-token"
    "oidc-encryption-key"
    "oidc-signature-key"
    "web-push-key"
  ];
  runtimeSecret = name: { "$stalwartSecret" = name; };
  provisioningPlan = pkgs.writeText "stalwart-provisioning.ndjson" (
    lib.concatMapStringsSep "\n" builtins.toJSON (stalwartProvisioningPlan {
      dnsProviderToken = runtimeSecret "dns-provider-token";
      oidcEncryptionKey = runtimeSecret "oidc-encryption-key";
      oidcSignatureKey = runtimeSecret "oidc-signature-key";
      webPushKey = runtimeSecret "web-push-key";
    })
    + "\n"
  );
  datastoreBootstrap = (pkgs.formats.json { }).generate "stalwart-config.json" {
    "@type" = "Sqlite";
    path = "${dataDir}/database.sqlite";
    poolMaxConnections = 10;
  };
in
{
  imports = [ ../modules/stalwart-upstream/provision.nix ];

  environment.systemPackages = [ mailPasswordSync ];

  security.acme.certs."${mailHost}" = {
    group = config.services.stalwart.group;
    reloadServices = [ "stalwart.service" ];
  };

  services.stalwart = {
    enable = true;
    package = pkgs.stalwart_0_16;
    stateVersion = "26.11";
    inherit dataDir;
    openFirewall = true;
    settings.server.listener = stalwartListeners;
    provision = {
      enable = true;
      reloadSettings = false;
      urls = [ "http://127.0.0.1:${toString (listenerPort "http")}" ];
      runtimePlan = {
        file = toString provisioningPlan;
        secretFiles = lib.genAttrs provisioningSecretNames (
          name: config.sops.secrets."stalwart/${name}".path
        );
        usernameFile = config.sops.secrets."stalwart/provisioning-username".path;
        passwordFile = config.sops.secrets."stalwart/provisioning-password".path;
        # Stalwart 0.16 rejects writes of these existing empty expressions.
        requiredFields =
          let
            emptyExpression = {
              "else" = "";
              match = { };
            };
          in
          {
            MtaQueueQuota.match = emptyExpression;
            SieveSystemInterpreter.defaultReturnPath = emptyExpression;
          };
      };
    };
  };

  sops.secrets = {
    "stalwart/provisioning-username" = provisioningSecret;
    "stalwart/provisioning-password" = provisioningSecret;
    "stalwart/dns-reconcile-password" = config.sops.mkHostSecret {
      owner = "stalwart";
      group = "stalwart";
      mode = "0400";
    };
  }
  // lib.genAttrs (map (name: "stalwart/${name}") provisioningSecretNames) (_: provisioningSecret);

  environment.etc."stalwart/config.json".source = datastoreBootstrap;

  systemd = {
    services.stalwart-dns-reconcile = {
      description = "Reconcile Stalwart-managed DNS records";
      wants = [
        "network-online.target"
        "sops-nix.service"
        "stalwart.service"
      ];
      after = [
        "network-online.target"
        "sops-nix.service"
        "stalwart.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        User = "stalwart";
        Group = "stalwart";
        RuntimeDirectory = "stalwart-dns-reconcile";
        Environment = "HOME=/run/stalwart-dns-reconcile";
        ExecStart = "${dnsReconcile}/bin/stalwart-dns-reconcile";
        LoadCredential = [
          "password:${config.sops.secrets."stalwart/dns-reconcile-password".path}"
        ];
      };
    };

    timers.stalwart-dns-reconcile = {
      description = "Daily Stalwart DNS reconciliation";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*-*-* 03:15:00";
        Persistent = true;
        RandomizedDelaySec = "15m";
        Unit = "stalwart-dns-reconcile.service";
      };
    };

    tmpfiles.rules = [
      "d /etc/stalwart 0755 root root -"
      "d /etc/stalwart/certs 0755 root root -"
      "L+ /etc/stalwart/certs/${mailHost}_ecc/fullchain.cer - - - - /var/lib/acme/${mailHost}/fullchain.pem"
      "L+ /etc/stalwart/certs/${mailHost}_ecc/${mailHost}.key - - - - /var/lib/acme/${mailHost}/key.pem"
    ];

    # The upstream module owns this unit. Only replace its incompatible TOML
    # command and storage preparation with the existing 0.16 JSON bootstrap.
    services.stalwart = {
      unitConfig = {
        ConditionPathExists = lib.mkForce [
          "${dataDir}/database.sqlite"
          "/etc/stalwart/config.json"
        ];
        RequiresMountsFor = [ dataDir ];
      };
      serviceConfig = {
        ExecStartPre = lib.mkForce [ ];
        ExecStart = lib.mkForce [
          ""
          "${pkgs.stalwart_0_16}/bin/stalwart --config=/etc/stalwart/config.json"
        ];
      };
    };
  };

  services.monit.checks = {
    stalwart = {
      type = "host";
      address = "127.0.0.1";
      group = mailGroups;
      conditions = ''
        if failed
          port ${toString (listenerPort "http")}
          protocol http
          with timeout 15 seconds
          for 3 cycles
        then alert
      '';
    };

    stalwart-mail-health = {
      type = "program";
      path = "${lib.getExe mailHealthCheck} ${mainDomain} ${dkimSelector}";
      group = mailGroups;
      dependsOn = [ "stalwart" ];
      every = 2;
      conditions = "if status != 0 for 3 cycles then alert";
    };
  }
  // lib.listToAttrs (map mkMailPortCheck mailPortChecks);
}
