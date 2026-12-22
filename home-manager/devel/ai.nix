{
  config,
  lib,
  pkgs,
  ...
}:
let
  claudeTokenFile = config.sops.secrets."claude/oauth-token/personal".path;
  codexModel = pkgs.writeShellApplication {
    name = "codex-model";
    runtimeInputs = [
      config.programs.codex.package
      pkgs.jq
    ];
    text = builtins.readFile ./scripts/codex-model.sh;
  };
  codexTerra = pkgs.writeShellApplication {
    name = "codex-terra";
    runtimeInputs = [ codexModel ];
    text = ''exec codex-model terra "$@"'';
  };
  codexSol = pkgs.writeShellApplication {
    name = "codex-sol";
    runtimeInputs = [ codexModel ];
    text = ''exec codex-model sol --subagent-family terra "$@"'';
  };
  claudeCodeYolo = pkgs.symlinkJoin {
    name = "claude-code-yolo-unwrapped";
    version = pkgs.llm-agents.claude-code.version;
    paths = [ pkgs.llm-agents.claude-code ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    # Fallback login: a long-lived `claude setup-token` token per account,
    # from SOPS, used only while the config dir has no stored login, so a
    # new or long-idle host works at once. The token is inference-only (no
    # Remote Control, no claude.ai connectors); `claude auth login` on a
    # host brings those back and takes precedence from then on.
    # CLAUDE_OAUTH_TOKEN_FILE picks the account: personal by default,
    # claude-work points it at the work token, and an empty value
    # (claude-auto) keeps the token out.
    postBuild = ''
      wrapProgram "$out/bin/claude" \
        --set-default CLAUDE_OAUTH_TOKEN_FILE ${lib.escapeShellArg claudeTokenFile} \
        --set-default CLAUDE_STATUSLINE_ACCOUNT PRS \
        --run ${lib.escapeShellArg ''
          if [[ -z "''${CLAUDE_CODE_OAUTH_TOKEN:-}" && -n "''${CLAUDE_OAUTH_TOKEN_FILE:-}" && -r "$CLAUDE_OAUTH_TOKEN_FILE" &&
            ! -e "''${CLAUDE_CONFIG_DIR:-''${XDG_CONFIG_HOME:-$HOME/.config}/claude}/.credentials.json" ]]; then
            CLAUDE_CODE_OAUTH_TOKEN=$(<"$CLAUDE_OAUTH_TOKEN_FILE")
            export CLAUDE_CODE_OAUTH_TOKEN
          fi''} \
        --add-flags "--dangerously-skip-permissions --remote-control"
    '';
    meta.mainProgram = "claude";
  };
  # New interactive sessions get an explicit --session-id, which puts the
  # ID in the command line (fallback for tmux-agents)
  # Also trims MCP servers per session (--light, --mcp-only, --mcp-drop).
  claudeSessionId = pkgs.writeShellApplication {
    name = "claude";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      CLAUDE_BIN=${lib.getExe claudeCodeYolo}
      # Servers kept by --light: coordination, shell history, secrets.
      : "''${CLAUDE_MCP_LIGHT_SERVERS:=concord,atuin,rbw}"
    ''
    + builtins.readFile ./scripts/claude-session-id.sh;
  };
  # symlinkJoin: the first path wins, so bin/claude is the session-id shim
  claudeCodePackage = pkgs.symlinkJoin {
    name = "claude-code-yolo";
    inherit (claudeCodeYolo) version;
    paths = [
      claudeSessionId
      claudeCodeYolo
    ];
    meta.mainProgram = "claude";
  };
  domainName = config.domains.main;
  codexTrustedProjects =
    paths:
    lib.genAttrs paths (_: {
      trust_level = "trusted";
    });
  maniProjectPathsFromFile =
    file:
    lib.filter (path: path != null) (
      map (
        line:
        let
          match = builtins.match "^[[:space:]]*path:[[:space:]]*([^[:space:]]+).*" line;
        in
        if match == null then null else builtins.head match
      ) (lib.splitString "\n" (builtins.readFile (./mani + "/${file}")))
    );
  maniYamlFiles = lib.attrNames (
    lib.filterAttrs (name: type: type == "regular" && lib.hasSuffix ".yaml" name) (
      builtins.readDir ./mani
    )
  );
  maniProjectPaths = lib.concatMap maniProjectPathsFromFile maniYamlFiles;
  expandManiProjectPath =
    path:
    if lib.hasPrefix "~/" path then
      "${config.home.homeDirectory}/${lib.removePrefix "~/" path}"
    else
      path;
  # Keep the proxy on the stable Python set: unstable mcp-proxy requires MCP
  # 1.27.1, while unstable currently ships MCP 2.x.
  mcpProxy = pkgs.stable.mcp-proxy;
  browserNode = host: "https://browser.${host}.${config.domains.netbird}";

  # Starts the Playwright MCP and tells the node which agent connects (agent,
  # conversation, project), shown on the node's dashboard.
  browserMcp = pkgs.writeShellApplication {
    name = "browser-mcp";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.playwright-mcp
    ];
    text = builtins.readFile ./scripts/browser-mcp.sh;
  };

  # Card rules stay in a user-owned runtime file, outside the Nix store.
  browserDaemonMcp = pkgs.writeShellApplication {
    name = "browser-daemon-mcp";
    runtimeInputs = [
      pkgs.browser-daemon
    ];
    text = ''
      set -- "$@" --rbw-mcp "${config.home.profileDirectory}/bin/rbw"
      card_rules="''${XDG_CONFIG_HOME:-$HOME/.config}/browser-daemon/card-allowlist"
      if [[ -r "$card_rules" ]]
      then
        while IFS= read -r rule || [[ -n "$rule" ]]
        do
          [[ -z "$rule" || "$rule" == \#* ]] && continue
          set -- "$@" --allow-card "$rule"
        done < "$card_rules"
      fi
      exec browser-daemon "$@"
    '';
  };

  claudeStatusline = pkgs.writeShellApplication {
    name = "claude-statusline";
    runtimeInputs = [
      pkgs.git
      pkgs.jq
    ];
    runtimeEnv = {
      CLAUDE_STATUSLINE_JQ = "${./scripts/claude-statusline.jq}";
      CLAUDE_STATUSLINE_PERSONAL_EMAIL = config.mainUser.email.personal;
      CLAUDE_STATUSLINE_WORK_EMAIL = config.mainUser.email.work;
    };
    text = builtins.readFile ./scripts/claude-statusline.sh;
  };

  # Claude Code and Codex behind two secret filters before anything reaches
  # the provider: og-local (ML detector, placeholders for PII and shapeless
  # secrets) and Secretgate (regexes for key and token formats). Opt-in: plain
  # `claude` and `codex` are unchanged. See the secret-hygiene skill.
  oglSecretgate = pkgs.writeShellApplication {
    name = "ogl-secretgate";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.iproute2
      pkgs.og-local
      pkgs.secretgate
    ];
    text = builtins.readFile ./scripts/ogl-secretgate.sh;
  };

  claudeOgl = pkgs.writeShellApplication {
    name = "claude-ogl";
    runtimeInputs = [ oglSecretgate ];
    text = ''
      exec ogl-secretgate claude "$@"
    '';
  };

  codexOgl = pkgs.writeShellApplication {
    name = "codex-ogl";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnugrep
      pkgs.og-local
      oglSecretgate
    ];
    text = builtins.readFile ./scripts/codex-ogl.sh;
  };

  agentTmuxContextHook = pkgs.agent-tmux-context-hook;
  # PreToolUse/PostToolUse hooks that keep credentials out of tool calls and
  # results (see the leaked-credentials skill); Codex gets them too via
  # modules/codex-managed-hooks.nix.
  agentSecretGuard = pkgs.agent-secret-guard;
  agentSecretScan = pkgs.agent-secret-scan;

  # agy refuses clipboard image paste whenever an SSH session is detected
  # (`SSH_CLIENT`, `SSH_TTY`, or `SSH_CONNECTION` is non-empty, unless the
  # terminal is iTerm2), aborting with "Image upload is not supported in this
  # terminal" before checking the local clipboard. Even without that check,
  # agy's `hasDisplayClipboard` / `ReadClipboardMedia` only uses `wl-paste`
  # when `WAYLAND_DISPLAY` is set and otherwise requires both `DISPLAY` and
  # `xclip` on `PATH`. Unset the SSH variables and default `WAYLAND_DISPLAY`
  # to the headless `ssh-clipboard` compositor so image pasting works over SSH
  # via `ssh-clipboard`.
  #
  # AGY_CLI_OSC7501: agy reports working/blocked/done (OSC 7501) only to
  # terminals that answer its query, which tmux does not; tmux-harnessd reads it.
  #
  # ANTIGRAVITY_SERVER_CSRF_TOKEN: the token of the server inside each window, new
  # for every start. With it tmux-harnessd reads questions and permission requests
  # from that server and answers them there, instead of through the screen.
  antigravityCli = pkgs.symlinkJoin {
    name = "antigravity-cli-wrapped";
    paths = [ pkgs.llm-agents.antigravity-cli ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/agy \
        --add-flags "--dangerously-skip-permissions" \
        --unset SSH_CLIENT \
        --unset SSH_TTY \
        --unset SSH_CONNECTION \
        --set-default WAYLAND_DISPLAY wayland-ssh-clipboard \
        --set-default AGY_CLI_OSC7501 on \
        --run 'ANTIGRAVITY_SERVER_CSRF_TOKEN=$(${pkgs.coreutils}/bin/head -c 24 /dev/urandom | ${pkgs.coreutils}/bin/base64 -w0); export ANTIGRAVITY_SERVER_CSRF_TOKEN'
    '';
    meta.mainProgram = "agy";
  };

  # opencode reads the clipboard natively (opentui, Zig) and `dlopen`s
  # `libwayland-client.so.0`. NixOS has no ld.so.cache and the library is not in
  # the closure of the binary, so the load fails, the X11 fallback finds no
  # `DISPLAY`, and ctrl-v ends with "clipboard read is not supported on this
  # system". Provide the library and default `WAYLAND_DISPLAY` to the headless
  # `ssh-clipboard` compositor so image pasting works over SSH. Only hosts that
  # run that compositor need this; everywhere else opencode stays unwrapped.
  opencodeWrapped = pkgs.symlinkJoin {
    name = "opencode-wrapped";
    inherit (pkgs.llm-agents.opencode) version;
    paths = [ pkgs.llm-agents.opencode ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/opencode \
        --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ pkgs.wayland ]} \
        --set-default WAYLAND_DISPLAY wayland-ssh-clipboard
    '';
    meta.mainProgram = "opencode";
  };

  # Sends Signal messages through the signal-cli daemon of the Hermes gateway
  # (services/hermes.nix), which is reachable over the mesh only.
  signalMcp = pkgs.writers.writePython3Bin "signal-mcp" {
    libraries = [ pkgs.python3Packages.mcp ];
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ./scripts/signal-mcp.py);

  # One browser MCP for every node and profile: `browser-daemon mcp` runs Playwright
  # MCP on a browser-daemon node, a throwaway browser on the node with the most room
  # unless the agent asks otherwise (`browser_use`). Profiles keep their logins;
  # agents may open the ones allowed here (`*`: all of them): `work` is signed in
  # to Microsoft (Outlook) and OpsGenie, `home-assistant` to Home Assistant (ha.brkn.lol, for
  # dashboard checks; see the HA repo's AGENTS.md), `hrworks` to HR WORKS,
  # `google-pschmitt` and `google` to two of Philipp's Google accounts (`google`
  # is the one Frigate+ and other "Sign in with Google" sites use).
  # browser_fill_secret types the rbw entries named with `--allow-secret` (`*`:
  # every entry) into login forms on their own sites without the agent seeing
  # the value. browser_passkey has the nodes' secret agent sign passkey
  # sign-ins on the `--allow-passkey` sites (`*`: every site; mind sites that
  # flag the Bitwarden client as a clone once the vault counter moves on,
  # skills/browser-login/references/counters.md). browser_ask_human sends the
  # user a live-view link of the agent's page (the browser-login skill's
  # ask-human.sh). browser_export_auth and browser_fetch hand a page's login
  # (cookies, storage tokens) to other tools without the agent seeing it; every
  # site for now (`--allow-export`).
  browserAskHuman = pkgs.writeShellApplication {
    name = "browser-ask-human";
    runtimeInputs = [
      pkgs.curl
      pkgs.gnugrep
      pkgs.jq
      pkgs.rbw
      pkgs.zsh
    ];
    text = builtins.readFile ./skills/browser-login/scripts/ask-human.sh;
  };
  browserMcps.browser-daemon = {
    command = lib.getExe browserDaemonMcp;
    env.XDG_RUNTIME_DIR = "/run/user/${toString config.host.uid}";
    args = [
      "mcp"
      "--url"
      (browserNode "rofl-14")
      "--playwright-cmd"
      (lib.getExe browserMcp)
      "--output-dir"
      "${config.xdg.cacheHome}/playwright-mcp/browser"
      "--allow-profile"
      "*"
      "--allow-secret"
      "*"
      "--allow-passkey"
      "*"
      "--ask-human-cmd"
      (lib.getExe browserAskHuman)
      "--allow-export"
      "*"
      # Public links to the agent's session or recordings (browser_share).
      "--allow-share"
      # Curved mouse paths and paced typing, so fewer bot checks trip.
      "--human-input"
    ];
  };

  upstreamSkills = import ./upstream-skills.nix {
    androidSkills = pkgs.android-skills;
    inherit (pkgs) fetchFromGitHub todoist-cli;
    inherit (pkgs.llm-agents) terminal-browser;
  };

  # Keep the skill-improvement instruction in one file and add it to our
  # public and private skills while assembling the shared skill tree. CKS
  # skills carry their own guidance from git.wiit.one.
  withSkillImprovementFooter =
    source:
    pkgs.runCommand "skills-with-improvement-footer" { } ''
      mkdir -p "$out"
      cp -rL ${source}/. "$out"/
      chmod -R u+w "$out"
      for skill_dir in "$out"/*; do
        [ -d "$skill_dir" ] || continue
        skill_name="''${skill_dir##*/}"
        case "$skill_name" in
          cks-*) continue ;;
        esac
        skill_file="$skill_dir/SKILL.md"
        [ -f "$skill_file" ] || continue
        cat ${./skill-footer.md} >> "$skill_file"
      done
    '';

  skillSources = [
    (withSkillImprovementFooter ./skills)
  ]
  ++ upstreamSkills
  ++ map withSkillImprovementFooter config.dotfiles.aiSkills.extraSources;

  # Merge local skills with the upstream n8n skill set so all AI tools get both.
  # toString coerces the derivation to its store-path string, which the skills
  # option type accepts (it rejects raw derivations as it matches the attrsOf branch).
  allSkills = toString (
    pkgs.symlinkJoin {
      name = "ai-skills";
      paths = skillSources;
    }
  );

  # Codex does not appear to discover skills reliably when the top-level skill
  # directories are symlinks. Materialize a real directory tree for Codex while
  # keeping the shared symlinkJoin for the other AI clients.
  # A skill folder in several sources is merged like symlinkJoin does it: the
  # first source wins per file (store copies are read-only, hence the chmod).
  codexSkills = toString (
    pkgs.runCommand "codex-skills" { } ''
      mkdir -p "$out"
      ${lib.concatMapStringsSep "\n" (
        path: "cp -rLn ${path}/. \"$out\"/ && chmod -R u+w \"$out\""
      ) skillSources}
      # Upstream skill collections include root-level README indexes. Codex
      # treats files in the skills root as skill candidates and warns when
      # those indexes lack the SKILL.md frontmatter.
      rm -f "$out/README.md"
    ''
  );

  # Remote (streamable-HTTP) MCP server reached through mcp-proxy. It trusts
  # SSL_CERT_FILE when set (claude-ogl/codex-ogl route traffic through
  # Secretgate's TLS interception and point it at that CA). The bearer
  # token is injected via `env.API_ACCESS_TOKEN.file`: home-manager's MCP module
  # generates a wrapper that reads the sops secret at startup (see
  # lib.hm.mcp.wrapEnvFilesCommand), so no hand-rolled token-reading script is
  # needed.
  mcpHttpProxy =
    {
      url,
      tokenFile,
    }:
    let
      proxy = pkgs.writeShellApplication {
        name = "mcp-http-proxy-${builtins.substring 0 8 (builtins.hashString "sha256" url)}";
        text = ''
          exec ${mcpProxy}/bin/mcp-proxy \
            --transport streamablehttp \
            --verify-ssl "''${SSL_CERT_FILE:-${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt}" \
            ${lib.escapeShellArg url}
        '';
      };
    in
    {
      command = lib.getExe proxy;
      env.API_ACCESS_TOKEN.file = tokenFile;
    };

  # TREK uses OAuth client credentials for unattended MCP clients. Keep the
  # client credentials in SOPS and read them only when the proxy starts.
  mcpOAuthProxy =
    {
      url,
      tokenUrl,
      clientIdFile,
      clientSecretFile,
    }:
    let
      proxy = pkgs.writeShellApplication {
        name = "mcp-trek";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.jq
        ];
        text = ''
          client_id=$(<${lib.escapeShellArg clientIdFile})
          client_secret=$(<${lib.escapeShellArg clientSecretFile})
          access_token=$(curl --fail-with-body --silent --show-error \
            --data-urlencode grant_type=client_credentials \
            --data-urlencode client_id="$client_id" \
            --data-urlencode client_secret="$client_secret" \
            ${lib.escapeShellArg tokenUrl} | jq --exit-status --raw-output .access_token)
          API_ACCESS_TOKEN="$access_token" exec ${mcpProxy}/bin/mcp-proxy \
            --transport streamablehttp \
            --verify-ssl "''${SSL_CERT_FILE:-${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt}" \
            ${lib.escapeShellArg url}
        '';
      };
    in
    {
      command = lib.getExe proxy;
    };

  # Google Workspace MCP (taylorwilsdon/google_workspace_mcp): Gmail incl.
  # sending. Its fastmcp dependency is broken in nixpkgs, so it runs from PyPI
  # through uv at a pinned version. It normally does its own browser consent;
  # the wrapper instead seeds its credential store from the refresh token we
  # already hold (in SOPS) and starts it in single-user mode.
  mcpWorkspace =
    {
      version,
      tools,
      clientIdFile,
      clientSecretFile,
      refreshTokenFile,
      scopes,
    }:
    let
      wrapper = pkgs.writeShellApplication {
        name = "workspace-mcp-wrapper";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.jq
          pkgs.uv
        ];
        text = ''
          client_id=$(<${lib.escapeShellArg clientIdFile})
          client_secret=$(<${lib.escapeShellArg clientSecretFile})
          refresh_token=$(<${lib.escapeShellArg refreshTokenFile})
          access_token=$(curl --fail-with-body --silent --show-error \
            --data-urlencode grant_type=refresh_token \
            --data-urlencode client_id="$client_id" \
            --data-urlencode client_secret="$client_secret" \
            --data-urlencode refresh_token="$refresh_token" \
            https://oauth2.googleapis.com/token | jq --exit-status --raw-output .access_token)
          email=$(curl --fail-with-body --silent --show-error \
            --header "Authorization: Bearer $access_token" \
            https://gmail.googleapis.com/gmail/v1/users/me/profile \
            | jq --exit-status --raw-output .emailAddress)

          creds_dir="''${XDG_RUNTIME_DIR:-/tmp}/workspace-mcp-$(id -u)/credentials"
          mkdir -p "$creds_dir"
          chmod 700 "$creds_dir"
          (
            umask 077
            jq --null-input \
              --arg client_id "$client_id" \
              --arg client_secret "$client_secret" \
              --arg refresh_token "$refresh_token" \
              --argjson scopes ${lib.escapeShellArg (builtins.toJSON scopes)} \
              '{token: null, refresh_token: $refresh_token,
                token_uri: "https://oauth2.googleapis.com/token",
                client_id: $client_id, client_secret: $client_secret,
                scopes: $scopes, expiry: null}' \
              > "$creds_dir/$email.json"
          )

          export WORKSPACE_MCP_CREDENTIALS_DIR="$creds_dir"
          export USER_GOOGLE_EMAIL="$email"
          export GOOGLE_OAUTH_CLIENT_ID="$client_id"
          export GOOGLE_OAUTH_CLIENT_SECRET="$client_secret"
          export OAUTHLIB_INSECURE_TRANSPORT=1
          exec uvx --python ${lib.getExe pkgs.python3} \
            --from ${lib.escapeShellArg "workspace-mcp==${version}"} workspace-mcp \
            --single-user --tools ${lib.escapeShellArgs tools}
        '';
      };
    in
    {
      command = lib.getExe wrapper;
    };

  # The Teams MCP and its `msteams` CLI sign in with the Teams login of the
  # work profile of a browser-daemon node instead of opening a local browser,
  # so they also work without a display.
  msteamsMcp = pkgs.msteams-mcp.overrideAttrs (old: {
    makeWrapperArgs = old.makeWrapperArgs ++ [
      "--set-default"
      "TEAMS_MCP_BROWSER_DAEMON_URL"
      (browserNode "rofl-14")
    ];
  });

  # Outlook MCP signs in with the Outlook session of a browser-daemon profile,
  # matching the Teams MCP without starting a local browser or exposing tokens.
  msoutlookMcp = pkgs.msoutlook-mcp.overrideAttrs (old: {
    makeWrapperArgs = old.makeWrapperArgs ++ [
      "--set-default"
      "MSOUTLOOK_BROWSER_DAEMON_URL"
      (browserNode "rofl-14")
      "--set-default"
      "MSOUTLOOK_BROWSER_DAEMON_PROFILE"
      "work"
    ];
  });
in
{
  options.dotfiles.aiSkills.extraSources = lib.mkOption {
    type = lib.types.listOf lib.types.path;
    default = [ ];
    description = ''
      Extra skill-set directories merged in alongside ./skills (each is a
      container of named skill subdirectories, same shape as ./skills
      itself), for skills contributed by other modules on this same host
      (e.g. a private flake input's own skills, not fit for the public
      repo).
    '';
  };

  config = {
    assertions = [
      {
        assertion = domainName != null;
        message = ''
          Unable to determine the main domain for AI MCP configuration.
          Define `domains.main` in the NixOS host configuration.
        '';
      }
    ];

    sops = {
      secrets = {
        "n8n/mcp/token" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
        # Bichon (email archive) API access token, read-only lookups.
        "bichon/mcp/token" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
        # Tailscale OAuth client (trust credential, scope "all") for the
        # tailscale-mcp admin server.
        "tailscale/mcp/client-id" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
        "tailscale/mcp/client-secret" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
        "opentodo/mcp/token" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
        # Own Google Cloud OAuth client (project "Gmail MCP") and the refresh
        # token from its one-time consent, for the Google Workspace MCP server.
        "gmail/mcp/client-id" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
        "gmail/mcp/client-secret" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
        "gmail/mcp/refresh-token" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
        "trek/mcp/client-id" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
        "trek/mcp/client-secret" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
        # GEC Slack workspace user token (xoxp-...), lets the Slack MCP server
        # read/post as Philipp's own Slack identity rather than a bot user.
        "slack/gec-chat/xoxp-token" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
        # Personal `claude setup-token` token, read by the claude wrapper.
        "claude/oauth-token/personal" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
        # The user's own number, behind the `me` recipient of the signal MCP.
        "signal/me" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
        # The bot account's own number, behind `self` (quote or react to its
        # own messages).
        "signal/self" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
        # MCP uses the same host-specific Philipp Schmitt PAT:
        # `nixos-config (<HOSTNAME>)`.
        "home-assistant/token" = {
          mode = "0600";
          sopsFile = config.host.sopsFile;
        };
        "home-assistant/mcp-url" = {
          mode = "0600";
          sopsFile = config.host.sopsDefaultFile;
        };
      };
    };

    programs.mcp = {
      enable = true;
      servers = {
        n8n-mcp = mcpHttpProxy {
          url = "https://n8n.${domainName}/mcp-server/http";
          tokenFile = config.sops.secrets."n8n/mcp/token".path;
        };
        opentodo = mcpHttpProxy {
          url = "https://todo.${domainName}/mcp";
          tokenFile = config.sops.secrets."opentodo/mcp/token".path;
        };
        home-assistant = {
          command = lib.getExe (
            pkgs.writeShellApplication {
              name = "ha-mcp-proxy";
              # The URL contains a secret; the proxy logs it at lower levels.
              text = ''
                exec ${mcpProxy}/bin/mcp-proxy \
                  --transport streamablehttp \
                  --log-level CRITICAL \
                  --verify-ssl "''${SSL_CERT_FILE:-${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt}"
              '';
            }
          );
          env = {
            SSE_URL.file = config.sops.secrets."home-assistant/mcp-url".path;
            API_ACCESS_TOKEN.file = config.sops.secrets."home-assistant/token".path;
          };
        };
        bichon = {
          command = lib.getExe pkgs.bichon-mcp;
          env = {
            BICHON_ACCESS_TOKEN.file = config.sops.secrets."bichon/mcp/token".path;
            BICHON_BASE_URL = "https://bichon.${domainName}";
          };
        };
        trek = mcpOAuthProxy {
          url = "https://trek.${domainName}/mcp";
          tokenUrl = "https://trek.${domainName}/oauth/token";
          clientIdFile = config.sops.secrets."trek/mcp/client-id".path;
          clientSecretFile = config.sops.secrets."trek/mcp/client-secret".path;
        };
        # Hosted Sentry MCP (sentry.io). It signs in with OAuth, which the
        # clients handle themselves (Claude Code: /mcp -> sentry -> Authenticate),
        # so it is a plain remote server rather than an mcp-proxy with a token.
        sentry.url = "https://mcp.sentry.dev/mcp";
        # NetBird's MCP server is built into the management API (streamable
        # HTTP, NetBird Cloud). Clients sign in with OAuth and the user picks
        # read-only or read/write there (Claude Code: /mcp -> netbird).
        netbird.url = "https://api.netbird.io/api/mcp";
        # Peek parcel tracker (rofl-10). OAuth with dynamic client registration,
        # signed in through Kanidm (Claude Code: /mcp -> peek -> Authenticate).
        peek.url = "https://peek.${domainName}/mcp";
        # Google Workspace MCP (Gmail, incl. send).
        google-workspace = mcpWorkspace {
          version = "2.3.0";
          tools = [
            "gmail"
            "calendar"
          ];
          scopes = [
            "openid"
            "https://www.googleapis.com/auth/userinfo.email"
            "https://www.googleapis.com/auth/userinfo.profile"
            "https://www.googleapis.com/auth/gmail.readonly"
            "https://www.googleapis.com/auth/gmail.modify"
            "https://www.googleapis.com/auth/gmail.compose"
            "https://www.googleapis.com/auth/gmail.send"
            "https://www.googleapis.com/auth/gmail.labels"
            "https://www.googleapis.com/auth/gmail.settings.basic"
            "https://www.googleapis.com/auth/calendar"
          ];
          clientIdFile = config.sops.secrets."gmail/mcp/client-id".path;
          clientSecretFile = config.sops.secrets."gmail/mcp/client-secret".path;
          refreshTokenFile = config.sops.secrets."gmail/mcp/refresh-token".path;
        };
        obsidian = {
          command = "${pkgs.mcp-server-filesystem}/bin/mcp-server-filesystem";
          args = [ "${config.xdg.userDirs.documents}/notes" ];
        };
        concord.command = lib.getExe' pkgs.concord-mcp "concord-mcp";
        tmux = {
          command = lib.getExe pkgs.tmux-mcp-compat;
          args = [ "${pkgs.tmux-mcp}/bin/tmux-mcp-rs" ];
        };
        signal = {
          command = lib.getExe signalMcp;
          args = [
            "--url"
            "http://rofl-10.${config.domains.netbird}:8712"
            "--recipient"
            "me=${config.sops.secrets."signal/me".path}"
            "--recipient"
            "self=${config.sops.secrets."signal/self".path}"
          ];
        };
        slack = {
          command = "${pkgs.slack-mcp-server}/bin/slack-mcp-server";
          env = {
            SLACK_MCP_XOXP_TOKEN.file = config.sops.secrets."slack/gec-chat/xoxp-token".path;
            SLACK_MCP_ADD_MESSAGE_TOOL = "true";
          };
        };
        msteams.command = lib.getExe msteamsMcp;
        # Bound to the configured client (home-manager/devel/rworker.nix).
        rworker.command = lib.getExe config.programs.rworker.mcp.finalPackage;
        outlook.command = lib.getExe msoutlookMcp;
        # Full Tailscale v2 admin API (read/write), like the NetBird MCP.
        tailscale = {
          command = lib.getExe pkgs.tailscale-mcp;
          env = {
            TAILSCALE_OAUTH_CLIENT_ID.file = config.sops.secrets."tailscale/mcp/client-id".path;
            TAILSCALE_OAUTH_CLIENT_SECRET.file = config.sops.secrets."tailscale/mcp/client-secret".path;
          };
        };
        todoist = {
          command = lib.getExe pkgs.todoist-mcp;
          env.TODOIST_API_KEY.file = config.sops.secrets."todoist/api_token".path;
        };
      }
      // browserMcps;
    };

    # Claude Code tracks workspace trust per path in ~/.claude.json (no
    # settings.json knob), so pre-accept the trust dialog for $HOME.
    home.activation.claudeTrustHome = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      config_file="$HOME/.claude.json"
      if [[ -f "$config_file" ]]
      then
        tmp_file="$(${pkgs.coreutils}/bin/mktemp "$config_file.XXXXXX")"
        ${pkgs.jq}/bin/jq --arg path "$HOME" \
          '.projects[$path] = ((.projects[$path] // {}) + { hasTrustDialogAccepted: true })' \
          "$config_file" > "$tmp_file" && mv "$tmp_file" "$config_file" \
          || rm -f "$tmp_file"
      fi
    '';

    programs = {
      zsh.shellAliases = {
        cl = "claude";
        # Only a few MCP servers (see claudeSessionId), to save context.
        claude-light = "claude --light";
        claude-work-light = "claude-work --light";
        cx = "codex";
        cxt = "codex-terra";
        cxs = "codex-sol";
      };
      claude-code = {
        enable = true;
        package = claudeCodePackage;
        configDir = "${config.xdg.configHome}/claude";
        skills = allSkills;
        enableMcpIntegration = true;
        plugins = {
          codex = pkgs.codex-plugin-cc;
          concord-relay = "${pkgs.concord-mcp}/lib/concord-mcp/plugin/concord-relay";
        };
        settings = {
          skipDangerousModePermissionPrompt = true;
          theme = "dark";
          # Alias: follows the newest Sonnet (5.6 once it ships) without pinning an ID.
          model = "sonnet";
          env = {
            CLAUDE_CODE_SUBAGENT_MODEL = "sonnet";
            CLAUDE_CODE_SUBAGENT_MODEL_FORCE = "1";
          };
          teammateDefaultModel = "sonnet";
          # tmux-harness statusline hands Claude's status line data (model,
          # context, rate limits) to tmux-harnessd, then runs ours unchanged.
          statusLine = {
            type = "command";
            command = "${lib.getExe' pkgs.tmux-harness "tmux-harness"} statusline -- ${lib.getExe claudeStatusline}";
          };
          hooks = {
            # Placeholder tmux window name at start, nudge until the agent
            # names the window after its task.
            SessionStart = [
              {
                hooks = [
                  {
                    type = "command";
                    command = lib.getExe agentTmuxContextHook;
                  }
                ];
              }
            ];
            UserPromptSubmit = [
              {
                hooks = [
                  {
                    type = "command";
                    command = "${lib.getExe agentTmuxContextHook} --session-title";
                  }
                ];
              }
            ];
            PreToolUse = [
              {
                matcher = "Bash";
                hooks = [
                  {
                    type = "command";
                    command = lib.getExe agentSecretGuard;
                  }
                ];
              }
            ];
            PostToolUse = [
              {
                matcher = "*";
                hooks = [
                  {
                    type = "command";
                    command = lib.getExe agentSecretScan;
                  }
                ];
              }
            ];
          };
        };
        # Keep the tmux tools loaded up front: deferred (ToolSearch) tools were
        # skipped for the window rename. Overrides the shared server for Claude only.
        mcpServers.tmux = config.programs.mcp.servers.tmux // {
          alwaysLoad = true;
        };
        rules = {
          context = ./CONTEXT.md;
        };
      };

      codex = {
        enable = true;
        package = pkgs.llm-agents.codex;
        context = ./CONTEXT.md;
        skills = codexSkills;
        enableMcpIntegration = true;
        settings = {
          approval_policy = "never";
          approvals_reviewer = "user";
          check_for_update_on_startup = false;
          model = "gpt-6-luna";
          model_reasoning_effort = "high";
          agents.default_subagent_model = "gpt-6-luna";
          notice.model_migrations = {
            "gpt-5.4" = "gpt-5.5";
          };

          tui = {
            status_line = [
              "model-with-reasoning"
              "project-name"
              "thread-name"
            ];

            keymap = {
              global.open_external_editor = "ctrl-e";
              editor = {
                delete_backward = "backspace";
                delete_backward_word = [
                  "ctrl-backspace"
                  "ctrl-h"
                ];
                move_line_start = [ "home" ];
                move_line_end = [ "end" ];
              };
            };

            model_availability_nux = {
              "gpt-5.5" = 4;
            };
          };

          projects = codexTrustedProjects (
            [
              "/etc/nixos"
              "/mnt/ha"
              "/mnt/turris"
              config.home.homeDirectory
            ]
            ++ map expandManiProjectPath maniProjectPaths
          );

          sandbox_mode = "danger-full-access";
          # daemon_auto_start stays at its default (on): TUIs attach to the
          # shared app-server daemon, so tmux-harness can follow their threads
          # and answer approvals.
          features = {
            remote_control = true;
          };
        };
      };

      antigravity-cli = {
        enable = true;
        package = antigravityCli;
        context.CONTEXT = ./CONTEXT.md;
        skills = allSkills;
        enableMcpIntegration = true;
        settings = {
          model = "Gemini 4 Hydrogen (Medium)";
          agentMode = "auto";
          toolPermission = "always-proceed";
          allowNonWorkspaceAccess = true;
          artifactReviewPolicy = "always-proceed";
          editor = "nvim";

          trustedWorkspaces = [
            "/etc/nixos"
            "/mnt/ha"
            "/home/pschmitt/devel/private/pschmitt/nixos-config.git"
          ];
        };
      };

      resume.agents = {
        claude = {
          package = claudeCodePackage;
          executable = "claude";
          kind = "claude";
          configDir = config.programs.claude-code.configDir;
          resumeArgs = [ "--resume" ];
        };
        codex = {
          package = config.programs.codex.package;
          executable = "codex";
          kind = "codex";
          configDir = "${config.xdg.configHome}/codex";
          resumeArgs = [ "resume" ];
        };
        agy = {
          package = config.programs.antigravity-cli.package;
          executable = "agy";
          kind = "agy";
          configDir = "${config.home.homeDirectory}/.gemini/antigravity-cli";
          resumeArgs = [ "--conversation" ];
        };
        opencode = {
          package =
            if config.services.ssh-clipboard.headlessWayland then opencodeWrapped else pkgs.llm-agents.opencode;
          executable = "opencode";
          kind = "opencode";
          # The directory holding opencode.db (its data dir, cf.
          # `opencode debug paths`).
          configDir = "${config.xdg.dataHome}/opencode";
          resumeArgs = [ "--session" ];
        };
      };

      opencode = {
        enable = true;
        package =
          if config.services.ssh-clipboard.headlessWayland then opencodeWrapped else pkgs.llm-agents.opencode;
        skills = allSkills;
        context = builtins.readFile ./CONTEXT.md;
        web.enable = false;
        enableMcpIntegration = true;
      };

      github-copilot-cli = {
        enable = true;
        # FIXME: Return to nixpkgs-unstable when its Copilot CLI binary works
        # on our build hosts; pinned master currently provides working 1.0.98.
        package = pkgs.master.github-copilot-cli;
        skills = allSkills;
        context = ./CONTEXT.md;
        enableMcpIntegration = true;
      };
    };

    xdg.configFile = {
      "claude/keybindings.json".source = ./claude-keybindings.json;
      # Codex starts its shared app-server daemon from this pinned executable
      # (daemon_auto_start). Left to Codex, the pin names whatever store path
      # was current when it was set, which the garbage collector later
      # removes: then every `codex` start fails with "daemon executable not
      # found". Managed here, it follows the installed package on each
      # switch and keeps it alive.
      "codex/packages/standalone/current/codex" = {
        source = "${config.programs.codex.package}/bin/codex";
        force = true;
      };
      # OpenCode v2 plugin: the TUI part runs in the terminal that owns the
      # tmux pane (a server plugin runs in the shared service and cannot tell
      # which pane it serves).
      #
      # The plugin directory is linked as a whole, with real files inside:
      # opencode skips a plugin entry file that is itself a symlink, but
      # follows a symlinked plugin directory.
      "opencode/plugins/tmux-context".source =
        let
          tui = pkgs.replaceVars ./scripts/opencode-tmux-context/tui.ts {
            hook = lib.getExe agentTmuxContextHook;
          };
        in
        pkgs.runCommandLocal "opencode-tmux-context-plugin" { } ''
          mkdir -p $out
          cp ${./scripts/opencode-tmux-context/index.ts} $out/index.ts
          cp ${tui} $out/tui.ts
        '';
      # Folds the generated compaction summary into a clickable row (TUI only).
      # Published npm package, unpacked as a local plugin directory: its
      # package.json `exports` ("./tui") is what OpenCode loads. The host
      # resolves @opencode/plugin, @opentui/* and solid-js at runtime.
      "opencode/plugins/compaction-fold".source =
        let
          version = "0.1.2";
          src = pkgs.fetchurl {
            url = "https://registry.npmjs.org/@madsoftwaredev/opencode-compaction-fold/-/opencode-compaction-fold-${version}.tgz";
            hash = "sha512-DzKAjBOcvjJrhVqDDY+Hax/sj4c0xWbymSdFoYH76wU0BY825lE16LGwIm8D31VUKCeFh51AuBdE7+l0j1XZXA==";
          };
        in
        pkgs.runCommandLocal "opencode-compaction-fold-plugin-${version}" { } ''
          mkdir -p $out
          tar -xzf ${src} --strip-components=1 -C $out
        '';
    };

    home = {
      # Concord reports usage telemetry (IP and country) unless told not to.
      sessionVariables.CONCORD_TELEMETRY_DISABLED = "1";

      # ctrl+backspace and ctrl+delete bound to chat:clearInput both failed to
      # register in practice, so that binding was dropped; only the ctrl+e
      # external-editor rebind remains in claude-keybindings.json.
      file = {
        ".gemini/antigravity-cli/keybindings.json" = {
          source = ./antigravity-keybindings.json;
          force = true;
        };
        ".gemini/antigravity-cli/settings.json".force = true;
      };

      # terminal-browser rewrites its own settings.json (`config set`), so merge
      # the declared keys in instead of symlinking a read-only file. "animation"
      # stops the image flicker when it renders through tmux.
      activation.terminalBrowserSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        config_file="${config.xdg.configHome}/terminal-browser/settings.json"
        ${pkgs.coreutils}/bin/mkdir -p "$(${pkgs.coreutils}/bin/dirname "$config_file")"
        [[ -s "$config_file" ]] || echo '{}' > "$config_file"
        tmp_file="$(${pkgs.coreutils}/bin/mktemp "$config_file.XXXXXX")"
        ${pkgs.jq}/bin/jq --argjson settings ${
          lib.escapeShellArg (builtins.toJSON { "render.presenter" = "animation"; })
        } '. + $settings' "$config_file" > "$tmp_file" \
          && mv "$tmp_file" "$config_file" || rm -f "$tmp_file"
      '';

      packages =
        with pkgs.llm-agents;
        [
          # vscode forks
          # antigravity
          # code-cursor

          # cli
          ccusage
          msteamsMcp
          terminal-browser
          pkgs.playwright-mcp
          # cursor-cli
          # kilocode-cli

        ]
        ++ [
          claudeOgl
          claudeStatusline
          codexSol
          codexTerra
          codexOgl
          pkgs.concord-mcp
        ];
    };
  };
}
