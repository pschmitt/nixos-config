# Secrets of the main Hermes and the environment file of its gateway. The
# restricted profiles keep theirs in profiles.nix.
{ config, inputs, ... }:
let
  inherit (import ./common.nix { inherit config; }) hermesNixFlakeDir signalCliPort;
  matrixUser = "@pschmitt:matrix.${config.domains.main}";
  hermesApiPort = 8642;
  rofl10SecretsFile = inputs.nixos-config-private.outPath + "/hosts/rofl-10/secrets.sops.yaml";
in
{
  sops = {
    secrets = {
      "n8n/mcp/token" = {
        sopsFile = config.sops.defaultSopsFile;
        mode = "0400";
      };
      "hermes/home-assistant/llat" = config.sops.mkHostSecret {
        owner = config.services.hermes-agent.user;
        group = config.services.hermes-agent.group;
        mode = "0400";
      };
      "hermes/matrix/password" = config.sops.mkHostSecret {
        mode = "0400";
      };
      "hermes/matrix/recovery-key" = config.sops.mkHostSecret {
        mode = "0400";
      };
      "hermes/github/pschmitt/token" = config.sops.mkHostSecret {
        mode = "0400";
      };
      "hermes/github/gh-brkn-lol/token" = config.sops.mkHostSecret {
        mode = "0400";
      };
      "hermes/signal/account" = config.sops.mkHostSecret {
        mode = "0400";
      };
      "hermes/signal/allowed-users" = config.sops.mkHostSecret {
        mode = "0400";
      };
      "hermes/signal/anika-user-id" = config.sops.mkHostSecret {
        mode = "0400";
      };
      "hermes/signal/group-allowed-users" = config.sops.mkHostSecret {
        mode = "0400";
      };
      "todoist/api_token" = {
        sopsFile = config.sops.defaultSopsFile;
        owner = config.services.hermes-agent.user;
        group = config.services.hermes-agent.group;
        mode = "0400";
      };
      "todoist/user_id" = {
        sopsFile = config.sops.defaultSopsFile;
        owner = config.services.hermes-agent.user;
        group = config.services.hermes-agent.group;
        mode = "0400";
      };
      "todoist/email" = {
        sopsFile = config.sops.defaultSopsFile;
        owner = config.services.hermes-agent.user;
        group = config.services.hermes-agent.group;
        mode = "0400";
      };
      "gpg/hermes/privateKey" = {
        sopsFile = rofl10SecretsFile;
        owner = config.services.hermes-agent.user;
        group = config.services.hermes-agent.group;
        mode = "0400";
      };
      "gpg/hermes/passphrase" = {
        sopsFile = rofl10SecretsFile;
        owner = config.services.hermes-agent.user;
        group = config.services.hermes-agent.group;
        mode = "0400";
      };
      "ssh/hermes-sops/privateKey" = {
        sopsFile = rofl10SecretsFile;
        owner = config.services.hermes-agent.user;
        group = config.services.hermes-agent.group;
        mode = "0400";
      };
      # Hermes' own identity for reaching its playwright-mcp targets, kept
      # separate from ssh/nix-remote-builder/mldsa44-ed25519/privkey so a leaked Hermes
      # credential doesn't also carry Nix distributed-build trust. Authorized
      # on rofl-13/rofl-14 for the dedicated hermes account (see
      # profiles/base/users/hermes.nix), and on fnuc for its dedicated hermes
      # account from that same shared user module. Hybrid post-quantum key
      # (ssh-mldsa44-ed25519); the old ed25519 key is gone.
      "ssh/hermes/mldsa44-ed25519/privateKey" = {
        sopsFile = rofl10SecretsFile;
        owner = config.services.hermes-agent.user;
        group = config.services.hermes-agent.group;
        mode = "0400";
      };
      # OpenAI-compatible API server (loopback only), used by alles.
      "hermes/apiServer/key" = config.sops.mkHostSecret {
        owner = config.services.hermes-agent.user;
        group = config.services.hermes-agent.group;
        mode = "0400";
      };
      # Mailbox passwords of hermes@ (main) and hermes-anika@ (Stalwart;
      # listed in mail-sources.json), read by the mail MCP server.
      "hermes/mail/main-password" = config.sops.mkHostSecret {
        owner = config.services.hermes-agent.user;
        group = config.services.hermes-agent.group;
        mode = "0400";
        restartUnits = [ "hermes-agent.service" ];
      };
      "hermes/mail/anika-password" = config.sops.mkHostSecret {
        owner = config.services.hermes-agent.user;
        group = config.services.hermes-agent.group;
        mode = "0400";
        restartUnits = [ "hermes-agent.service" ];
      };
      "age/hermes-sops/keys.txt" = {
        sopsFile = rofl10SecretsFile;
        owner = config.services.hermes-agent.user;
        group = config.services.hermes-agent.group;
        mode = "0400";
      };
    };
    templates = {
      "hermes/mcp.env" = {
        content = ''
          MCP_N8N_API_KEY=${config.sops.placeholder."n8n/mcp/token"}
          HERMES_AGENT_HELP_GUIDANCE=For GitHub interactions, prefer the gh-brkn-lol account by default: use the github-gh-brkn-lol MCP server or gh-brkn-lol command. Use the github-pschmitt MCP server or gh-pschmitt command only when the pschmitt account is specifically needed; verify identity before account-sensitive actions and do not switch credentials without explicit instruction. For host Nix changes, initialize the checkout with hermes-nixos-init if ${hermesNixFlakeDir} is missing, edit that checkout, run nixos-rebuild dry-build --flake ${hermesNixFlakeDir}#rofl-10, then run hermes-nixos-apply to request the privileged switch.
          HASS_URL=https://ha.${config.domains.main}
          HASS_TOKEN=${config.sops.placeholder."hermes/home-assistant/llat"}
          MATRIX_HOMESERVER=https://matrix-client.matrix.org
          MATRIX_PASSWORD=${config.sops.placeholder."hermes/matrix/password"}
          MATRIX_USER_ID=@hermes-brkn:matrix.org
          MATRIX_ALLOWED_USERS=@pschmitt:one.ems.host,${matrixUser}
          MATRIX_E2EE_MODE=required
          MATRIX_DEVICE_ID=HERMESROFL10
          MATRIX_RECOVERY_KEY=${config.sops.placeholder."hermes/matrix/recovery-key"}
          GH_BRKN_LOL_TOKEN=${config.sops.placeholder."hermes/github/gh-brkn-lol/token"}
          GH_PSCHMITT_TOKEN=${config.sops.placeholder."hermes/github/pschmitt/token"}
          GH_TOKEN=${config.sops.placeholder."hermes/github/gh-brkn-lol/token"}
          IMMICH_API_KEY=${config.sops.placeholder."immich/immich-face-to-album/apiKey"}
          SIGNAL_HTTP_URL=http://127.0.0.1:${toString signalCliPort}
          API_SERVER_ENABLED=true
          API_SERVER_HOST=127.0.0.1
          API_SERVER_PORT=${toString hermesApiPort}
          API_SERVER_KEY=${config.sops.placeholder."hermes/apiServer/key"}
          SIGNAL_ACCOUNT=${config.sops.placeholder."hermes/signal/account"}
          SIGNAL_ALLOWED_USERS=${config.sops.placeholder."hermes/signal/allowed-users"}
          HERMES_ANIKA_SIGNAL_USER_ID=${config.sops.placeholder."hermes/signal/anika-user-id"}
          # Group chats: restricted to the one allowed group (see
          # hermes/signal/group-allowed-users), and only respond when
          # actually @-mentioned so it doesn't talk over every message
          # (gateway/platforms/signal.py).
          SIGNAL_GROUP_ALLOWED_USERS=${config.sops.placeholder."hermes/signal/group-allowed-users"}
          SIGNAL_REQUIRE_MENTION=true
        '';
        mode = "0400";
        restartUnits = [
          "hermes-agent.service"
          "signal-cli-daemon.service"
        ];
      };
      "todoist-cli/config.json" = {
        path = "${config.services.hermes-agent.stateDir}/.config/todoist-cli/config.json";
        owner = config.services.hermes-agent.user;
        group = config.services.hermes-agent.group;
        content = ''
          {
            "config_version": 2,
            "users": [
              {
                "id": "${config.sops.placeholder."todoist/user_id"}",
                "email": "${config.sops.placeholder."todoist/email"}",
                "auth_mode": "unknown",
                "api_token": "${config.sops.placeholder."todoist/api_token"}"
              }
            ],
            "user": {
              "defaultUser": "${config.sops.placeholder."todoist/user_id"}"
            }
          }
        '';
        mode = "0400";
        restartUnits = [ "hermes-agent.service" ];
      };
    };
  };
}
