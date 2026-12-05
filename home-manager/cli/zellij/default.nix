# Zellij port of the tmux setup in ../tmux (proof of concept). Opt-in: tmux
# stays the default, `zj` starts or attaches the zellij sessions.
{
  config,
  hostname,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  agentStatus = import ./agent-status.nix { inherit pkgs; };

  zj = pkgs.writeShellApplication {
    name = "zj";
    runtimeInputs = with pkgs; [
      procps
      zellij
    ];
    text = builtins.readFile ./scripts/zj.sh;
  };
  # tmad (tmux new -A -D -s main): attach main, detaching other clients;
  # tmam (tmux attach -t main): attach main, other clients stay
  zjad = pkgs.writeShellScriptBin "zjad" ''
    exec ${lib.getExe zj} -D main
  '';
  zjam = pkgs.writeShellScriptBin "zjam" ''
    exec ${lib.getExe zj} main
  '';

  # tmux-ssh-split's own argument handling, sourced by zj-ssh-split
  tmuxPlugins = import ../tmux/plugins.nix { inherit inputs pkgs; };
  sshSplitPlugin = (lib.findFirst (p: p.name == "tmux-ssh-split") null tmuxPlugins).plugin;
  zjSshSplit = pkgs.writeShellApplication {
    name = "zj-ssh-split";
    runtimeInputs = with pkgs; [
      coreutils
      gawk
      gnugrep
      jq
      procps
      zellij
    ];
    runtimeEnv.TMUX_SSH_SPLIT_LIB = "${dirOf sshSplitPlugin.rtp}/scripts/tmux-ssh-split.sh";
    text = builtins.readFile ./scripts/zj-ssh-split.sh;
  };

  hostAlias =
    if config.dotfiles.promptHostAlias != null then config.dotfiles.promptHostAlias else hostname;

  # zellij-agentbar draws the tabs: the status line (as in tmux; at the top
  # while the sidebar shows) and the sidebar that prefix e shows (compact;
  # prefix E switches to the full column, a strip above the panes on narrow
  # terminals). One shared plugin instance serves all of them.
  agentbar = "${pkgs.zellij-agentbar}/${pkgs.zellij-agentbar.plugin}";
  # The tmux window icons, `COMMAND[:AGENT] ICON [#COLOR]` rules; AGENT is
  # the claude wrapper's name (the config dir), as tmux's @agent
  windowIcons = import ../tmux/window-icons.nix;
  agentbarIcons = lib.concatStringsSep ";" (
    lib.concatMap (
      entry:
      map (
        command:
        "${command}${lib.optionalString (entry ? agent) ":${entry.agent}"} ${entry.icon}${
          lib.optionalString (entry ? color) " #${entry.color}"
        }"
      ) entry.commands
    ) windowIcons.icons
  );
  agentbarPane = role: size: ''
    pane size=${toString size} borderless=true {
        plugin location="file:${agentbar}" {
            role "${role}"
            icons "${agentbarIcons}"
            default_icon "${windowIcons.default}"
            host "${hostAlias}"
            host_color "${config.dotfiles.promptColor}"
            home "${config.home.homeDirectory}"
            default_mode "hidden"
            last_mode "compact"
        }
    }
  '';
  # The sidebar sits right of the panes. A layout fills only a top-level
  # `children` with a pane, so new tabs get their own template with the pane
  # in place.
  tabTemplate = name: children: ''
    ${name} {
        ${agentbarPane "status-top" 1}
        ${agentbarPane "strip" 1}
        pane split_direction="vertical" {
            ${children}
            ${agentbarPane "compact" 3}
            ${agentbarPane "full" 28}
        }
        ${agentbarPane "status" 1}
    }
  '';
  layout = ''
    layout {
        ${tabTemplate "default_tab_template" "children"}
        ${tabTemplate "new_tab_template" "pane"}
        tab {
            pane
        }
    }
  '';
in
{
  home.packages = [
    pkgs.zellij
    zj
    zjad
    zjam
    zjSshSplit
    agentStatus
  ];

  xdg.configFile = {
    "zellij/config.kdl".source = ./config.kdl;
    "zellij/layouts/default.kdl".text = layout;
  };

  # The plugin draws only with its permissions; grant them up front (zellij
  # keys them by the plugin's path), dropping older builds' entries
  home.activation.zellijAgentbarPermissions = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    perms="${config.xdg.cacheHome}/zellij/permissions.kdl"
    run mkdir -p "$(dirname "$perms")"
    if ! grep -qF '"${agentbar}"' "$perms" 2>/dev/null
    then
      tmp=$(mktemp)
      ${lib.getExe pkgs.gawk} '/^"\/nix\/store\/[^"]*-zellij-agentbar-[^"]*" \{/ { skip = 1 } !skip { print } /^\}/ { skip = 0 }' \
        "$perms" > "$tmp" 2>/dev/null || true
      printf '"%s" {\n    ChangeApplicationState\n    RunCommands\n    ReadApplicationState\n}\n' ${lib.escapeShellArg agentbar} >> "$tmp"
      run install -m 0644 "$tmp" "$perms"
      rm -f "$tmp"
    fi
  '';
}
