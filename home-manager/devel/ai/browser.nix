# Browser automation: the browser-daemon MCP server and terminal-browser.
{
  browserNode,
  config,
  lib,
  pkgs,
  ...
}:
let
  # Starts the Playwright MCP and tells the node which agent connects (agent,
  # conversation, project), shown on the node's dashboard.
  browserMcp = pkgs.writeShellApplication {
    name = "browser-mcp";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.playwright-mcp
    ];
    text = builtins.readFile ../scripts/browser-mcp.sh;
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
    text = builtins.readFile ../skills/browser-login/scripts/ask-human.sh;
  };
in
{
  programs.mcp.servers.browser-daemon = {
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

  home = {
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

    packages = [
      pkgs.llm-agents.terminal-browser
      pkgs.playwright-mcp
    ];
  };
}
