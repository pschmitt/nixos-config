# Builders for the MCP servers that the main Hermes (mcp.nix) and the
# restricted profiles (profiles.nix) share. Not a module: import it as
# `import ./mcp-lib.nix { inherit config lib pkgs; }`.
{
  config,
  lib,
  pkgs,
}:
let
  inherit (import ./common.nix { inherit config; }) scansInbox scansMaxAgeHours;
in
rec {
  # Browsers: the same browser-daemon MCP as Philipp's Claude and Codex sessions
  # (home-manager/devel/ai.nix). One MCP covers every node and profile
  # (`browser_use`); a throwaway browser on the node with the most room is the
  # default. It starts the Playwright MCP through browser-mcp, which tells the
  # node which agent connects (AI_AGENT=hermes below) and from which machine.
  # Authentication: a node answers only to the cluster secret or a token
  # derived from it. Hermes gets such a token (browserToken below), never the
  # secret: a token cannot fill in logins, start runs or manage nodes.
  # Not passed: --allow-secret, --allow-passkey, --ask-human-cmd and --rbw
  # (they need an rbw vault and the user's secret agent, which this service
  # user does not have).
  browserTokenFile = "/run/hermes-browser/token";
  # Runs as root before each start of the gateway. Tokens last 30 days and the
  # MCP reads the file once, so the unit's RuntimeMaxSec stays below that.
  browserToken = pkgs.writeShellApplication {
    name = "hermes-browser-token";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      group="$1"
      install -d -m 0750 -o root -g "$group" ${dirOf browserTokenFile}
      umask 077
      tmp="$(mktemp ${browserTokenFile}.XXXXXX)"
      trap 'rm -f "$tmp"' EXIT
      # The secret goes to curl on stdin, never on the command line.
      printf 'header = "X-Browser-Cluster-Secret: %s"\n' \
        "$(< ${config.sops.secrets."browser-daemon/cluster-secret".path})" |
        curl --fail --silent --show-error --max-time 10 --retry 3 --retry-connrefused --config - \
          ${browserNode "rofl-14"}/api/auth/token |
        jq -erj .token > "$tmp"
      chown "root:$group" "$tmp"
      chmod 0440 "$tmp"
      mv -f "$tmp" ${browserTokenFile}
    '';
  };
  browserNode = host: "https://browser.${host}.${config.domains.netbird}";
  browserMcp = pkgs.writeShellApplication {
    name = "browser-mcp";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.playwright-mcp
    ];
    text = builtins.readFile ../../home-manager/devel/scripts/browser-mcp.sh;
  };
  browserDaemonMcp =
    {
      outputDir,
      extraArgs ? [ ],
    }:
    {
      command = lib.getExe' pkgs.browser-daemon "browser-daemon";
      args = [
        "mcp"
        "--url"
        (browserNode "rofl-14")
        "--playwright-cmd"
        (lib.getExe browserMcp)
        "--output-dir"
        "${config.services.hermes-agent.stateDir}/playwright-mcp/${outputDir}"
        "--secret-file"
        browserTokenFile
      ]
      ++ extraArgs;
      env.AI_AGENT = "hermes";
      connect_timeout = 30;
      timeout = 90;
    };
  browserMcps = {
    # The main Hermes (Signal, Matrix, ...): every tool, and the saved profiles
    # and logins the user allows agents here.
    browser-daemon = browserDaemonMcp {
      outputDir = "browser";
      extraArgs = [
        "--allow-profile"
        "*"
        "--allow-export"
        "*"
      ];
    };
    # Throwaway browsing, without access to the saved profiles or cookie
    # export.
    browser-daemon-import = browserDaemonMcp { outputDir = "browser-import"; };
  };

  # Send and read mail in a profile's own mailbox: Hermes' email platform
  # only answers incoming mail and has no send or read tools.
  hermesMailMcp = pkgs.writers.writePython3Bin "hermes-mail-mcp" {
    libraries = [ pkgs.python3Packages.mcp ];
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ../scripts/hermes-mail-mcp.py);
  mailMcp =
    {
      # Key of the password secret, hermes/mail/<key>-password.
      key,
      localPart,
      displayName,
      # The profile's Hermes home, relative to the state dir.
      home,
      # Where the profile's chats put shared files, relative to home.
      uploadDirs,
    }:
    let
      inherit (config.services.hermes-agent) stateDir;
      homeDir = "${stateDir}/${home}";
    in
    {
      command = lib.getExe hermesMailMcp;
      env = {
        MAIL_ADDRESS = "${localPart}@${config.domains.main}";
        MAIL_FROM_NAME = displayName;
        MAIL_PASSWORD_FILE = config.sops.secrets."hermes/mail/${key}-password".path;
        MAIL_SMTP_HOST = "mail.${config.domains.main}";
        MAIL_SMTP_PORT = "465";
        MAIL_IMAP_PORT = "993";
        # Only files shared in the profile's chats or saved from its mail,
        # never the rest of the state dir (keys, configs). The model sees
        # them as @file:<path below the state dir>.
        MAIL_ATTACH_BASE = stateDir;
        MAIL_ATTACH_DIRS = lib.concatMapStringsSep ":" (d: "${homeDir}/${d}") (
          uploadDirs ++ [ "mail-attachments" ]
        );
        MAIL_SAVE_DIR = "${homeDir}/mail-attachments";
      };
      connect_timeout = 30;
      timeout = 90;
    };

  hermesScansMcp = pkgs.writers.writePython3Bin "hermes-scans-mcp" {
    libraries = [ pkgs.python3Packages.mcp ];
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ../scripts/hermes-scans-mcp.py);
  scansMcp =
    { home }:
    let
      inherit (config.services.hermes-agent) stateDir;
    in
    {
      command = lib.getExe hermesScansMcp;
      env = {
        SCAN_SOURCE_DIR = scansInbox;
        SCAN_COPY_DIR = "${stateDir}/${home}/scans";
        SCAN_ATTACH_BASE = stateDir;
        SCAN_MAX_AGE_HOURS = toString scansMaxAgeHours;
      };
      connect_timeout = 30;
      timeout = 60;
    };
}
