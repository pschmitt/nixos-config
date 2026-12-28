{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  # rofl-10's dedicated post-quantum (mldsa44-ed25519) unlock identity (see the
  # services.luks-ssh-unlock-fleet.selfKeyPath override in hosts/rofl-10).
  unlockerPubkeyPq = "ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVAG6KxyvxzSjELu1PRi4opcsp5nGaalg18RMv+e+O0VdYLhC9HjE4fvnXFQdCyuwyIiQZ12yPfSSeTFiW9dsjz/3HNnOjnnafD3rJjP839lsWv3n50LIVf5jCxUed++m2FhCD9/PBaA/VWvNrwPYO6bCG78btO5DhM/+Ql4bnFgRgJKekLCnvS8kEfc6neszmiam27iua1o+RbRI6C53s/lpY+4PhG2N2yGsIAlQu5mit7tA7PEC9Q5hGdZGENxOrFKtVcZQBAHXE37Xd/H+p7NGxloyWOVOsXj1GCUxiyeQjGe4AwwFM7DaQmDOfeGdmEhrSW/REK3RdDeTj0YWHWY7Bl6zkVV3BF9cssTmxpTqbKQKdd8mV6fQUnt0fbKFhK7EbybV+phIfXPB6Dn1iGp20+5z7AoInyZTImTCFbRvajfkPvy7ik0JRb2sOCGqT7SMj3/3glk4ynwCCLH8v6Sy0rO0slmWZhMj6ra+x5+fNMwQqw98Izu1ucYD4aav3R/rR/TlUWPXO5o5xE9dQjd24UZF275hCFie2XqC8cFkrfEhZ9XqM0JqKd0vlf3LxSTpH6ab7zh9oEwZCnsGZviQYE/I13OkbHyaykLWNG7+LJYhHWuNBq1mSyv7jQq5/G3mZdVTG00N5iH3wgce/pBNrgG4H8uuOLXeRGYlqIC3WvSYFkZHEpSJik927eqETeaYhrs7GhRMutEG9EqPHue39QQB1Js5QzPZo6QPeO6hsm0hIYmpOYFatlGrC+VVBVvR1VhM32Tk+2gI5TQMYgTu/sbfAdvomDwnb0Nxm8zA0tAI4sFINwtPfjKTmq88tSJ2R0R9dY1Z/RUdDvhd+o4a96GkN3TO+Sfl5GS4tuDzP3KYS04kMAeKp2Sd/Cf1G8IsCyxPQjrklTlbqsXZoi0xNxAERzeLhcdn1IakhSYEi5KHVEVlTIX0wcISAMs8Rg38NJQIxF72UuLeyq4TzFsjycQ57WPWfYY+XAbKYyq4MUHgd96E9nholjds3sjH/Rk96/CR8Dy9LgOr7sLiesITJoq0H8Q0UsAlC8kIUVgiSa6BEdordiA6C7aZcZK3vIt6FPDJnUb7qTK5Io2+TlgnR8M9DjQm9GOzVhz9hG2iWnDxLRv98L0nMZnOqmPhnsyO4qut2h07tSv4ncpVx9zwBUTZiCmH76DjF5BhTkied1bbyVmGkxqBjwIthSHM4rbxPrWPgoFQlbGlCecEOGcOI0Ac8el7nui5dH5mGKT8ktEC1OZAUJAb4wcmXhkuw/0hTZnulhE1HIDCxbHC/VpPZlhfd1FOUBJ/gKWH2iH7iAF07vdzvwGh3MqgpP/pvGlNUQjLf2TKMw6Jd2VcxqynOMHR+jSOHiQHsM+u+jap6llGMNQag0OQKg56vgwVvcZJ7RyaNTK0EDwkV6P6IsJOGj1+HhgpM4p8yr3MIuZZ3W4gX8ZQrTe47bUtlNtKgNZhW5qmirSdn0fYn5j8fKWoAT5oAQfrgqJtVA1LSP+J5JM8BBrHA1yu7yQh6sKLBwyFZHl/7NKzG00EKk1P+wEwbUIG9fiemQBryyTF8d2jK/9EtQ698JagpU2rv0FUur5OAygQzOHNKR9bJKZX01njy7Y9YCWbU2/zAEtULH+EofvV4gXPuYCFabQXamyQPbk5IJpclznxJagV60pIzdu2l0bXcH40rLP9ctkpOTi0+wf9NZF5eWMZMEpOdD7eBbpAXCAC7M7kOYe4DtZFZ6VvrZlSzaCabW+64m+K83DwK75R+5cpIozizM87kOImm0 rofl-10-luks-ssh-unlock-pq";

  # The PiKVM's self-signed certificate (CN=localhost), pinned by its SHA-256.
  pikvmFingerprint = "AF:55:29:1D:9A:A4:07:0B:62:ED:50:F5:A9:E0:55:68:8E:2E:0D:BB:7A:B9:4E:D9:78:EF:7E:78:0E:A1:4F:B7";

  # Every event goes to Home Assistant too; a refusal there becomes a phone
  # notification whose "Unlock anyway" approves it (config.d/luks_ssh_unlock.yaml
  # in the HA config). Local-only webhook: HA reads the refusal itself over
  # SSH before it shows anything, so the id is not a secret.
  haWebhookUrl = pkgs.writeText "luks-ssh-unlock-webhook-url" "http://${config.networking.homeLan.homeAssistant}:8123/api/webhook/luks_ssh_unlock";
  # Home Assistant's SSH key (the container on hv), allowed to list and
  # approve refused unlocks and nothing else.
  homeAssistantKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKtJvOe/V+obZ1lS2L/qUAUVDUSFapVKin07BUZSHAU7 root@a0d7b954-ssh";

  encryptedRootHealthcheck = "/run/current-system/sw/bin/findmnt -J / | /run/current-system/sw/bin/jq -er '.filesystems[] | select(.target == \"/\") | .source | test(\"encrypted\")'";

  targets = [
    {
      name = "fnuc";
      hostname = "fnuc.lan";
      # Not an OpenStack VM: no console log in the tui.
      tuiCommands = [ "console=" ];
      # Its screen and keyboard: port 2 of the TESmart switch behind the PiKVM.
      pikvmPort = 2;
      hasInitrdCheck = true;
      # fnuc/lrz's dm-crypt mappers are named "encrypted"/"data-encrypted".
      healthcheckCmd = encryptedRootHealthcheck;
    }
    {
      name = "ge2";
      hostname = "ge2.lan";
      # Not an OpenStack VM: no console log in the tui.
      tuiCommands = [ "console=" ];
      hasInitrdCheck = true;
      # Secure Boot with our own keys, like gk4.
      hasTpmGate = true;
      healthcheckCmd = encryptedRootHealthcheck;
      dhcpListener = {
        enable = true;
        interface = "any";
        clientHostname = "ge2";
      };
    }
    {
      name = "gk4";
      hostname = "gk4.lan";
      # Not an OpenStack VM: no console log in the tui.
      tuiCommands = [ "console=" ];
      hasInitrdCheck = true;
      # Secure Boot with our own keys (profiles/features/secure-boot.nix): the
      # passphrase is only sent while PCR 7 (Secure Boot state and keys)
      # matches what the booted host reported at its previous boot.
      hasTpmGate = true;
      healthcheckCmd = "/run/current-system/sw/bin/findmnt -J / | /run/current-system/sw/bin/jq -er '.filesystems[] | select(.target == \"/\") | .source | test(\"luks-root\")'";
      dhcpListener = {
        enable = true;
        interface = "any";
        clientHostname = "gk4";
      };
    }
    {
      name = "lrz";
      hostname = "lrz.lan";
      # Not an OpenStack VM: no console log in the tui.
      tuiCommands = [ "console=" ];
      # Its screen and keyboard: port 1 of the TESmart switch behind the PiKVM.
      pikvmPort = 1;
      hasInitrdCheck = true;
      # Secure Boot with our own keys, like gk4.
      hasTpmGate = true;
      healthcheckCmd = encryptedRootHealthcheck;
      dhcpListener = {
        enable = true;
        interface = "any";
        clientHostname = "lrz";
      };
    }
    {
      name = "oci-01";
      hostname = "oci-01.brkn.lol";
      # Oracle Cloud, not OpenStack: the serial console first, the graphical
      # one as the second view (LSU closes the other view's connection; OCI
      # allows one per instance).
      serialConsole.type = "oci";
      console.type = "oci";
      defaultView = "serialConsole";
      # oci-01 was migrated from Ubuntu to full NixOS; it now has its own
      # initrd SSH host keys and is unlockable like the rest of the fleet.
      hasInitrdCheck = true;
      healthcheckCmd = encryptedRootHealthcheck;
    }
    {
      name = "oci-03";
      hostname = "oci-03.brkn.lol";
      # Oracle Cloud, not OpenStack: the serial console first, the graphical
      # one as the second view (LSU closes the other view's connection; OCI
      # allows one per instance).
      serialConsole.type = "oci";
      console.type = "oci";
      defaultView = "serialConsole";
      hasInitrdCheck = true;
      healthcheckCmd = encryptedRootHealthcheck;
    }
    {
      name = "rofl-10";
      hostname = "rofl-10.brkn.lol";
      # OpenStack: its noVNC console in the tui (the CLI uses $OS_CLOUD), and
      # its console log (the cloud has no serial consoles).
      console.type = "openstack";
      serialConsole = {
        type = "openstack";
        parameters.mode = "log";
      };
      hasInitrdCheck = true;
      healthcheckCmd = encryptedRootHealthcheck;
    }
    {
      name = "rofl-11";
      hostname = "rofl-11.brkn.lol";
      # OpenStack: its noVNC console in the tui (the CLI uses $OS_CLOUD), and
      # its console log (the cloud has no serial consoles).
      console.type = "openstack";
      serialConsole = {
        type = "openstack";
        parameters.mode = "log";
      };
      hasInitrdCheck = true;
      healthcheckCmd = encryptedRootHealthcheck;
    }
    {
      name = "rofl-12";
      hostname = "rofl-12.brkn.lol";
      # OpenStack: its noVNC console in the tui (the CLI uses $OS_CLOUD), and
      # its console log (the cloud has no serial consoles).
      console.type = "openstack";
      serialConsole = {
        type = "openstack";
        parameters.mode = "log";
      };
      hasInitrdCheck = true;
      healthcheckCmd = encryptedRootHealthcheck;
    }
    {
      name = "rofl-13";
      hostname = "rofl-13.brkn.lol";
      # OpenStack: its noVNC console in the tui (the CLI uses $OS_CLOUD), and
      # its console log (the cloud has no serial consoles).
      console.type = "openstack";
      serialConsole = {
        type = "openstack";
        parameters.mode = "log";
      };
      hasInitrdCheck = true;
      healthcheckCmd = encryptedRootHealthcheck;
    }
    {
      name = "rofl-14";
      hostname = "rofl-14.brkn.lol";
      # OpenStack: its noVNC console in the tui (the CLI uses $OS_CLOUD), and
      # its console log (the cloud has no serial consoles).
      console.type = "openstack";
      serialConsole = {
        type = "openstack";
        parameters.mode = "log";
      };
      hasInitrdCheck = true;
      healthcheckCmd = encryptedRootHealthcheck;
    }
    {
      name = "rofl-15";
      hostname = "rofl-15.brkn.lol";
      # OpenStack: its noVNC console in the tui (the CLI uses $OS_CLOUD), and
      # its console log (the cloud has no serial consoles).
      console.type = "openstack";
      serialConsole = {
        type = "openstack";
        parameters.mode = "log";
      };
      hasInitrdCheck = true;
      healthcheckCmd = encryptedRootHealthcheck;
    }
    {
      name = "rofl-16";
      hostname = "rofl-16.brkn.lol";
      # OpenStack: its noVNC console in the tui (the CLI uses $OS_CLOUD), and
      # its console log (the cloud has no serial consoles).
      console.type = "openstack";
      serialConsole = {
        type = "openstack";
        parameters.mode = "log";
      };
      hasInitrdCheck = true;
      healthcheckCmd = encryptedRootHealthcheck;
    }
    {
      name = "rofl-wiit-01";
      hostname = "rofl-wiit-01.brkn.lol";
      pushUser = "luks-push-rofl-wiit-01";
      # OpenStack: its noVNC console in the tui and its console log (the
      # cloud has no serial consoles). It lives in the -nix project, not the
      # one $OS_CLOUD points at.
      console = {
        type = "openstack";
        parameters.cloud = "internal-employee-pschmitt-nix";
      };
      serialConsole = {
        type = "openstack";
        parameters = {
          cloud = "internal-employee-pschmitt-nix";
          mode = "log";
        };
      };
      hasInitrdCheck = true;
      healthcheckCmd = encryptedRootHealthcheck;
    }
  ];

  # By default, each importing host unlocks every other fleet member.
  fleetConfig = config.services.luks-ssh-unlock-fleet;
  otherTargets = lib.filter (
    target:
    target.name != config.networking.hostName
    && (fleetConfig.targetNames == null || lib.elem target.name fleetConfig.targetNames)
  ) targets;

  # Most importers authenticate as themselves with the personal key. Cloud
  # hosts that shouldn't hold a copy of it override this option instead (see
  # hosts/rofl-10/default.nix); its public half is trusted below via
  # users.users.root.openssh.authorizedKeys.keys.
  selfSshKey = config.services.luks-ssh-unlock-fleet.selfKeyPath;

  # Every target's own secrets.sops.yaml already backs up its regular and
  # initrd SSH host public keys (recorded there for disaster recovery), but
  # that file also holds unrelated per-host secrets (personal SSH private
  # key, tokens, ...) with a recipient list scoped to that host alone --
  # widening it so other fleet members could decrypt just the pubkeys would
  # over-grant access to everything else in it. luks.sops.yaml is already
  # narrowly scoped to LUKS-unlock material and already lists exactly the
  # hosts that need it (fnuc, lrz, rofl-10 -- the only importers of this
  # module), so the pubkeys are copied there instead (same bytes, correctly
  # scoped file) and referenced from there, rendered via sops.templates so a
  # target's key rotation flows through automatically (with a matching
  # service restart) instead of relying on a hand-bootstrapped file under
  # /srv.
  luksSecretsFile =
    target: inputs.nixos-config-private.outPath + "/hosts/${target.name}/luks.sops.yaml";

  # User names are limited to 31 characters: long host names set a shorter
  # pushUser (luks-push-<host>) here and push.user on the host itself.
  pushUser = target: target.pushUser or "luks-ssh-unlock-push-${target.name}";

  pubkeySecret = target: keySet: algo: {
    name = "ssh/${target.name}/${keySet}/${algo}/pubkey";
    value = {
      sopsFile = luksSecretsFile target;
      key = "ssh/${keySet}/${algo}/pubkey";
    }
    // lib.optionalAttrs (target.hasInitrdCheck && keySet == "host_keys" && algo == "ed25519") {
      group = pushUser target;
      mode = "0440";
    };
  };

  secretsForTarget =
    target:
    [
      {
        name = "luks/${target.name}/passphrase";
        value = {
          sopsFile = luksSecretsFile target;
          key = "luks/root";
          # The unit reads it once, through LoadCredential: without a restart
          # it keeps sending the old passphrase after a rotation.
          restartUnits = [ "luks-ssh-unlock-${target.name}.service" ];
        };
      }
      (pubkeySecret target "host_keys" "ed25519")
      (pubkeySecret target "host_keys" "rsa")
      (pubkeySecret target "host_keys" "mldsa44-ed25519")
    ]
    ++ lib.optionals target.hasInitrdCheck [
      (pubkeySecret target "initrd_host_keys" "ed25519")
      (pubkeySecret target "initrd_host_keys" "rsa")
      (pubkeySecret target "initrd_host_keys" "mldsa44-ed25519")
    ]
    # The PiKVM password, for the dashboard, which runs as the main user.
    ++ lib.optional (!sharedConsoles && target ? pikvmPort) {
      name = "luks-ssh-unlock/${target.name}/pikvm-password";
      value = {
        sopsFile = luksSecretsFile target;
        key = "pikvm/password";
        owner = config.mainUser.username;
        mode = "0400";
      };
    };

  # A known_hosts line just needs "<hostname> <keytype> <base64key>"; the
  # backed-up pubkey secrets are already full "<keytype> <base64key> ..."
  # lines, so prefixing the target's connection hostname is enough.
  knownHostsTemplate =
    target: keySet:
    lib.concatMapStringsSep "\n"
      (
        algo: "${target.hostname} " + config.sops.placeholder."ssh/${target.name}/${keySet}/${algo}/pubkey"
      )
      [
        "ed25519"
        "rsa"
        "mldsa44-ed25519"
      ]
    + "\n";

  templatesForTarget =
    target:
    [
      {
        name = "luks-ssh-unlock/${target.name}/known_hosts";
        value = {
          content = knownHostsTemplate target "host_keys";
          restartUnits = [ "luks-ssh-unlock-${target.name}.service" ];
        };
      }
    ]
    ++ lib.optionals target.hasInitrdCheck [
      {
        name = "luks-ssh-unlock/${target.name}/known_hosts_initrd";
        value = {
          content = knownHostsTemplate target "initrd_host_keys";
          restartUnits = [ "luks-ssh-unlock-${target.name}.service" ];
        };
      }
    ];

  sharedConsoles = config.programs.console.enable or false;

  createInstance = target: {
    type = "systemd";
    inherit (target) hostname;
    tuiCommands = target.tuiCommands or [ ];
    consoleName =
      if sharedConsoles && (target ? pikvmPort || target ? console) then target.name else null;
    serialConsole = if sharedConsoles then null else target.serialConsole or null;
    console =
      if sharedConsoles then
        null
      else if target ? pikvmPort then
        {
          type = "pikvm";
          url = "https://pikvm.${config.domains.tailscale}";
          passwordFile = config.sops.secrets."luks-ssh-unlock/${target.name}/pikvm-password".path;
          tlsFingerprint = pikvmFingerprint;
          # kvmd numbers the TESmart ports from 0.
          switchOutput = "server${toString (target.pikvmPort - 1)}_switch";
          switchInput = "server${toString (target.pikvmPort - 1)}_led";
        }
      else
        target.console or null;
    defaultView = target.defaultView or config.services.luks-ssh-unlock.tui.defaultView;
    key = selfSshKey;
    passphraseFile = config.sops.secrets."luks/${target.name}/passphrase".path;
    sshKnownHostsFile = config.sops.templates."luks-ssh-unlock/${target.name}/known_hosts".path;
    initrdKnownHostsFile =
      if target.hasInitrdCheck then
        config.sops.templates."luks-ssh-unlock/${target.name}/known_hosts_initrd".path
      else
        null;
    jumpHost =
      if fleetConfig.jumpHost == null then
        null
      else
        {
          inherit (fleetConfig.jumpHost) hostname username port;
          enable = true;
          key = if fleetConfig.jumpHost.key == null then selfSshKey else fleetConfig.jumpHost.key;
        };

    forceIpv4 = true;
    sleepInterval = 30;

    # Sniffing a target's DHCP traffic only works from its own L2 segment;
    # importers that reach targets through a jump host are off-LAN.
    dhcpListener = lib.optionalAttrs (fleetConfig.jumpHost == null) (target.dhcpListener or { });

    initrdCheck = {
      enable = target.hasInitrdCheck;
      paranoid = true;
      requireSignature = true;
      tpm.enable = target.hasTpmGate or false;
      pushReceiver = lib.optionalAttrs target.hasInitrdCheck {
        enable = true;
        allowPush = false;
        user = pushUser target;
        authorizedKeysFile = config.sops.secrets."ssh/${target.name}/host_keys/ed25519/pubkey".path;
      };
    };

    healthcheck = {
      enable = true;
      command = target.healthcheckCmd;
    };

    # A refused unlock (changed initrd or PCRs) can be approved once, from
    # the phone through Home Assistant.
    approvals.enable = true;

    notifications = {
      enable = true;
      webhook.urlFile = haWebhookUrl;
      mail = {
        enable = true;
        recipient = config.mainUser.email.personal;
        from = "luks-ssh-unlock <${config.networking.hostName}@${config.domains.main}>";
        subject = "LUKS SSH Unlocker: #hostname -> #event_type";
      };
    };
  };
in
{
  imports = [ inputs.luks-ssh-unlock.nixosModules.default ];

  config = {
    assertions = [
      {
        assertion =
          fleetConfig.targetNames == null
          || lib.all (name: lib.elem name (map (target: target.name) targets)) fleetConfig.targetNames;
        message = "services.luks-ssh-unlock-fleet.targetNames contains an unknown fleet target.";
      }
    ];

    # Fleet-internal trust: the unlocker identity is authorized as root on
    # every fleet member, both in the booted system (healthchecks, initrd
    # checksum fetch) and in the initrd SSH server (the actual unlock).
    users.users.root.openssh.authorizedKeys.keys = lib.mkAfter [ unlockerPubkeyPq ];
    boot.initrd.network.ssh.authorizedKeys = lib.mkAfter [ unlockerPubkeyPq ];

    # SOPS secrets: LUKS passphrase and SSH host pubkeys from each target
    # host's own private files.
    sops.secrets = lib.listToAttrs (lib.concatMap secretsForTarget otherTargets);

    # Rendered known_hosts files, one pair (regular + initrd) per target.
    sops.templates = lib.listToAttrs (lib.concatMap templatesForTarget otherTargets);

    services.luks-ssh-unlock = {
      enable = true;
      # Console log of the selected target in the `luks-ssh-unlock tui` dashboard.
      tui.extraCommands = [ "console=zsh -lc 'zhj openstack::console-log {name}'" ];
      # Open the graphical console of the targets that have one.
      tui.defaultView = "console";
      approvals.ssh = {
        enable = true;
        authorizedKeys = [ homeAssistantKey ];
      };
      instances = lib.listToAttrs (
        map (target: {
          inherit (target) name;
          value = createInstance target;
        }) otherTargets
      );
    };
  };
}
