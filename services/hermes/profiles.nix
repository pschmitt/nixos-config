# Restricted Hermes profiles: their settings, keys and .env files, and the
# script that writes them into the state dir before every start.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (import ./mcp-lib.nix { inherit config lib pkgs; }) browserMcps mailMcp scansMcp;
  inherit
    (import ./packages.nix {
      inherit
        config
        inputs
        lib
        pkgs
        ;
    })
    hermesHaPlugin
    ;

  # The hermes-agent module deep-merges `settings` into the mutable
  # config.yaml and never deletes a key, so MCP servers dropped from Nix stay on
  # disk. List them here and they are removed before every start. Only these
  # keys: others (bitwarden, github) may have been added by hand.
  retiredMcpServers = [
    # ha-mcp, replaced by the homeassistant plugin.
    "home-assistant"
    "stricknani-importer"
    # The single GitHub server, now github-gh-brkn-lol; the personal account is gone.
    "github"
    "github-pschmitt"
    "playwright-browserless-fnuc"
    "playwright-browserless-rofl-13"
    "playwright-browserless-rofl-14"
    "browser-daemon-fnuc"
    "browser-daemon-rofl-13"
    "browser-daemon-rofl-14"
    "browser-daemon-rofl-15"
    "browser-daemon-rofl-16"
  ];
  inherit (config.services.hermes-agent) modelRouting;
  profileRouting =
    name:
    modelRouting.profiles.${name} or {
      settings = { };
      environment = "";
    };
  profileSettings = name: lib.recursiveUpdate modelRouting.settings (profileRouting name).settings;
  # Restricted Hermes profiles, served by the API server under /p/<name>/v1
  # (GATEWAY_MULTIPLEX_PROFILES). The main profile keeps every tool for
  # Signal, Matrix and the API server's default route (alles). Each profile
  # here carries only the tools its caller may use, keeps its own memory, and
  # borrows the main profile's model credentials (read-only fallback to the
  # global auth.json pool). Written over on every start.
  hermesProfiles = {
    # Stricknani's link imports read untrusted pages, so a page may try to
    # steer the model. It gets no built-in tools and only the listed browser
    # tools, in a throwaway browser. Never add browser_run_code_unsafe (runs
    # code in the Playwright process, as this user) or browser_file_upload.
    stricknani = profileSettings "stricknani" // {
      agent.system_prompt = "";
      plugins.enabled = [ ];
      mcp_servers.browser-daemon-import = browserMcps.browser-daemon-import // {
        tools = {
          include = [
            "browser_click"
            "browser_close"
            "browser_evaluate" # runs inside the page, for image addresses
            "browser_find"
            "browser_navigate"
            "browser_navigate_back"
            "browser_press_key"
            "browser_snapshot"
            "browser_wait_for"
          ];
          prompts = false;
          resources = false;
        };
      };
      platform_toolsets.api_server = [ "browser-daemon-import" ];
      known_plugin_toolsets.api_server = [ "homeassistant" ];
    };
    # Anika in the alles app: the house and everyday helpers, no shell, code,
    # GitHub, n8n or logged-in browsers.
    anika = profileSettings "anika" // {
      agent.system_prompt = "";
      plugins.enabled = [ "homeassistant" ];
      # Tools only: the main profile owns the Home Assistant event connection.
      platforms.homeassistant.enabled = false;
      mcp_servers.mail = mailMcp {
        key = "anika";
        localPart = "hermes-anika";
        displayName = "Hermes (Anika)";
        home = ".hermes/profiles/anika";
        uploadDirs = [
          "attachments"
          "uploads"
          # Copies of the latest scan (mcp_servers.scans).
          "scans"
        ];
      };
      mcp_servers.scans = scansMcp { home = ".hermes/profiles/anika"; };
      platform_toolsets = {
        api_server = [
          "web"
          "vision"
          "memory"
          "skills"
          "cronjob"
          "todo"
          "clarify"
          "session_search"
          "homeassistant"
          "mail"
          "scans"
        ];
        signal = hermesProfiles.anika.platform_toolsets.api_server;
        cron = hermesProfiles.anika.platform_toolsets.api_server;
      };
    };
    # Cheap profile: whatever modelRouting.profiles.edge routes to (the edge
    # inference models), a few harmless tools, no shell, mail or house access.
    edge = profileSettings "edge" // {
      agent.system_prompt = "";
      plugins.enabled = [ ];
      platform_toolsets.api_server = [
        "web"
        "memory"
        "skills"
        "todo"
        "clarify"
        "session_search"
      ];
    };
  };
  hermesProfileFiles = lib.mapAttrs (
    name: settings: (pkgs.formats.yaml { }).generate "hermes-profile-${name}.yaml" settings
  ) hermesProfiles;

  hermesPruneRetiredMcp = pkgs.writeShellApplication {
    name = "hermes-prune-retired-mcp";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.yq-go
    ];
    text = ''
      config="${config.services.hermes-agent.stateDir}/.hermes/config.yaml"
      [[ -f "$config" ]] || exit 0
      # The API server's default route is the full main Hermes (alles); the
      # restricted toolsets moved to profiles (hermesProfiles).
      yq -i 'del(.platform_toolsets.api_server) | del(.known_plugin_toolsets.api_server)' "$config"
      profiles="${config.services.hermes-agent.stateDir}/.hermes/profiles"
      install -d -m 0750 "$profiles"
      ${lib.concatStrings (
        lib.mapAttrsToList (name: file: ''
          # Managed Hermes homes require these directories before startup.
          install -d -m 0750 "$profiles/${name}"/{cron,sessions,logs,memories}
          install -m 0640 ${file} "$profiles/${name}/config.yaml"
          install -m 0600 ${config.sops.templates."hermes/profile-${name}.env".path} "$profiles/${name}/.env"
          ${lib.optionalString (lib.elem "homeassistant" hermesProfiles.${name}.plugins.enabled) ''
            # The module links extraPlugins into the main profile only. The
            # empty plugins/homeassistant dir stops the left-core migration
            # from trying to install it.
            install -d -m 0750 "$profiles/${name}"/plugins/homeassistant
            ln -sfn ${hermesHaPlugin} "$profiles/${name}/plugins/nix-managed-homeassistant"
          ''}
        '') hermesProfileFiles
      )}
      for name in ${lib.escapeShellArgs retiredMcpServers}
      do
        NAME="$name" yq -i 'del(.mcp_servers[strenv(NAME)])' "$config"
      done
      chmod 0660 "$config"
    '';
  };
in
{
  sops = {
    secrets = {
      # One API key per restricted profile (hermesProfiles): a profile's key
      # only opens its own /p/<name>/ route, never the full main Hermes.
      "hermes/apiServer/stricknaniKey" = config.sops.mkHostSecret { mode = "0400"; };
      "hermes/apiServer/anikaKey" = config.sops.mkHostSecret { mode = "0400"; };
      "hermes/apiServer/edgeKey" = config.sops.mkHostSecret { mode = "0400"; };
    };
    templates = {
      # Each profile reads its own .env (copied into the profile at start).
      "hermes/profile-stricknani.env" = {
        content = ''
          API_SERVER_KEY=${config.sops.placeholder."hermes/apiServer/stricknaniKey"}
          ${(profileRouting "stricknani").environment}
        '';
        owner = config.services.hermes-agent.user;
        mode = "0400";
        restartUnits = [ "hermes-agent.service" ];
      };
      "hermes/profile-edge.env" = {
        content = ''
          API_SERVER_KEY=${config.sops.placeholder."hermes/apiServer/edgeKey"}
          ${(profileRouting "edge").environment}
        '';
        owner = config.services.hermes-agent.user;
        mode = "0400";
        restartUnits = [ "hermes-agent.service" ];
      };
      "hermes/profile-anika.env" = {
        content = ''
          API_SERVER_KEY=${config.sops.placeholder."hermes/apiServer/anikaKey"}
          HASS_URL=https://ha.${config.domains.main}
          HASS_TOKEN=${config.sops.placeholder."alles/haToken/abergmann"}
          SIGNAL_HOME_CHANNEL=${config.sops.placeholder."hermes/signal/anika-user-id"}
          ${(profileRouting "anika").environment}
        '';
        owner = config.services.hermes-agent.user;
        mode = "0400";
        restartUnits = [ "hermes-agent.service" ];
      };
    };
  };

  services.hermes-agent.settings = {
    profile_routes = [
      {
        name = "anika-signal";
        platform = "signal";
        profile = "anika";
        user_id = "\${HERMES_ANIKA_SIGNAL_USER_ID}";
      }
    ];
  };

  systemd.services.hermes-agent = {
    # Serve hermesProfiles under /p/<name>/ on the shared API server.
    environment.GATEWAY_MULTIPLEX_PROFILES = "true";
    # After the unit's preStart script (1000), before the steps of mcp.nix
    # (1200) and agent.nix (1300).
    serviceConfig.ExecStartPre = lib.mkOrder 1100 [ (lib.getExe hermesPruneRetiredMcp) ];
  };
}
