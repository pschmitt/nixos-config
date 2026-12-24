# The gateway: package, base settings, identities and its systemd unit.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (import ./common.nix { inherit config; }) ghConfigRoot;
  inherit
    (import ./packages.nix {
      inherit
        config
        inputs
        lib
        pkgs
        ;
    })
    ghBrknLol
    ghPschmitt
    hermesHaPlugin
    hermesMountHa
    hermesNixosApply
    hermesNixosInit
    hermesPmPackages
    hermesSkills
    hermesVersion
    ;
  gpgHome = "${config.services.hermes-agent.stateDir}/.gnupg";
  sopsAgeKeyFile = config.sops.secrets."age/hermes-sops/keys.txt".path;
in
{
  services.hermes-agent = {
    enable = true;
    package = inputs.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
      version = hermesVersion;
      pmPackages = hermesPmPackages;
    };
    extraPlugins = [ hermesHaPlugin ];
    addToSystemPackages = true;
    stateDir = "/srv/hermes";
    workingDirectory = "/srv/hermes/workspace";
    extraPackages = [
      pkgs.gh
      pkgs.gnupg
      pkgs.sops
      pkgs.ssh-to-age
      pkgs.nix
      pkgs.nixos-rebuild
      pkgs.todoist-cli
      pkgs.tmux
      hermesNixosApply
      hermesNixosInit
      hermesMountHa
      ghBrknLol
      ghPschmitt
    ]
    ++ (with pkgs.llm-agents; [
      claude-code
      codex
    ]);
    settings = config.services.hermes-agent.modelRouting.settings // {
      plugins.enabled = [ "homeassistant" ];
      # Explicitly empty: the module merges settings into config.yaml and
      # never deletes a key that was removed here, so a former prompt would
      # otherwise linger.
      agent.system_prompt = "";
      # The API server's default route has every tool (alles). Restricted
      # callers (Stricknani's untrusted imports, Anika's alles chat, edge) use the
      # profiles in hermesProfiles under /p/<name>/v1.
      tool_loop_guardrails = {
        hard_stop_enabled = true;
        hard_stop_after = {
          exact_failure = 5;
          idempotent_no_progress = 5;
        };
      };
      skills.external_dirs = [ "${hermesSkills}" ];
    };
  };

  systemd = {
    services.hermes-agent = {
      environment = {
        GNUPGHOME = gpgHome;
        SOPS_AGE_KEY_FILE = sopsAgeKeyFile;
      };
      path = [
        pkgs.bash
        pkgs.coreutils
        pkgs.curl
        pkgs.gh
        pkgs.git
        pkgs.jq
        ghBrknLol
        ghPschmitt
      ];
      serviceConfig = {
        EnvironmentFile = [ config.sops.templates."hermes/mcp.env".path ];
        # Runs after the steps of profiles.nix (1100) and mcp.nix (1200).
        ExecStartPre = lib.mkOrder 1300 [
          "${pkgs.coreutils}/bin/install -d -m 0700 ${gpgHome}"
          "${pkgs.coreutils}/bin/install -d -m 0700 ${ghConfigRoot}/gh-brkn-lol ${ghConfigRoot}/pschmitt"
          "${pkgs.gnupg}/bin/gpg --batch --yes --homedir ${gpgHome} --pinentry-mode loopback --passphrase-file ${
            config.sops.secrets."gpg/hermes/passphrase".path
          } --import ${config.sops.secrets."gpg/hermes/privateKey".path}"
        ];
        # Keep the optional SSHFS mount writable when it is present without
        # resolving its automount while this service's namespace is created.
        ProtectSystem = lib.mkForce "full";
      };
    };

    tmpfiles.rules = [
      # Hermes' left-core migration only checks for plugins/homeassistant, but
      # the module links extraPlugins as plugins/nix-managed-<name>. Without
      # this empty marker dir (no plugin.yaml, so the loader ignores it) every
      # start tries `plugins install homeassistant`, which fails on the
      # read-only store, and posts a warning into chat.
      "d ${config.services.hermes-agent.stateDir}/.hermes/plugins/homeassistant 2770 ${config.services.hermes-agent.user} ${config.services.hermes-agent.group} - -"
      # Applies the linger setting below immediately on activation, instead of
      # waiting for the linger-users.service (wantedBy multi-user.target) to
      # run on next boot.
      "f /var/lib/systemd/linger/${config.services.hermes-agent.user}"
    ];
  };

  # Hermes' cron/Kanban workers are restart-safe by crossing `systemd-run
  # --user --scope`, which requires this account's user systemd manager (and
  # its D-Bus session) to be running. Without linger, that manager never
  # starts for a service account that never logs in, so /run/user/<uid> is
  # missing and every scheduled job fails before it is even invoked. Home
  # Manager cannot set this (it's an account property), so it must be
  # declared here. See NousResearch/hermes-agent's nix-setup docs and
  # hermes_cli/gateway.py.
  users.users.${config.services.hermes-agent.user} = {
    linger = true;
    # Its `nixos-rebuild dry-build` fetches the private flake input with the
    # system GitHub token (profiles/base/nix/secrets.nix).
    extraGroups = [ "nix-access-tokens" ];
  };

  # The playwright-* MCP servers pass -o IdentityFile explicitly, but
  # any other ssh Hermes runs on its own (e.g. from a shell tool call) has no
  # identity to fall back to otherwise -- the hermes-agent account has no
  # ~/.ssh/id_* files, so bare `ssh <host>` fails with "Permission denied
  # (publickey)" even though the key file itself is readable by this user.
  # Scope the default identity to this account via a system-wide Match block
  # instead of writing into $HOME/.ssh, since hermes-agent's home dir is
  # otherwise fully managed by the service itself.
  programs.ssh.extraConfig = ''
    Match User ${config.services.hermes-agent.user}
      IdentityFile ${config.sops.secrets."ssh/hermes/mldsa44-ed25519/privateKey".path}
      IdentitiesOnly yes
  '';
}
