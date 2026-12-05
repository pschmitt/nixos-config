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

  # zellij-agentbar draws the tabs: the status line (as in tmux, at the top
  # while the sidebar shows) and the sidebar that prefix e shows (compact;
  # prefix E switches to the full column, a strip above the panes on narrow
  # terminals). One shared plugin instance serves all of them.
  agentbarBuild = "${pkgs.zellij-agentbar}/${pkgs.zellij-agentbar.plugin}";
  # Sessions load it from a path that stays the same across builds, so
  # reloading them picks up a new build (see the activation below)
  agentbarRel = "zellij/plugins/zellij-agentbar.wasm";
  agentbar = "${config.xdg.dataHome}/${agentbarRel}";
  agentbarPermissions = [
    "ChangeApplicationState"
    "ReadApplicationState"
    "ReadCliPipes"
    "RunCommands"
  ];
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
        ${lib.concatStringsSep "\n" config.programs.zellij.extraTabPanes}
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

  # The `native` layout tries zellij's own tab bar instead of the agentbar:
  # zellij shows the agent states (OSC 7501) as markers itself, and
  # zj-tabnames names the tabs "ICON COMMAND", or only ICON in compact mode
  # (prefix e)
  tabIcons = pkgs.writeText "zj-tab-icons.tsv" (
    lib.concatMapStrings (
      entry:
      lib.concatMapStrings (command: "${command}\t${entry.agent or ""}\t${entry.icon}\n") entry.commands
    ) windowIcons.icons
  );
  zjTabnames = pkgs.writeShellApplication {
    name = "zj-tabnames";
    runtimeInputs = with pkgs; [
      coreutils
      jq
      zellij
    ];
    runtimeEnv = {
      ZJ_TAB_ICONS = tabIcons;
      ZJ_TAB_DEFAULT_ICON = windowIcons.default;
    };
    text = builtins.readFile ./scripts/zj-tabnames.sh;
  };
  nativeLayout = ''
    layout {
        default_tab_template {
            children
            pane size=1 borderless=true {
                plugin location="compact-bar"
            }
            ${lib.concatStringsSep "\n" config.programs.zellij.extraTabPanes}
        }
    }
  '';
in
{
  options.programs.zellij.extraTabPanes = lib.mkOption {
    type = lib.types.listOf lib.types.lines;
    default = [ ];
    description = "KDL panes appended to every tab of the default layout, below the status line.";
  };

  config = {
    home.packages = [
      pkgs.zellij
      zj
      zjad
      zjam
      zjSshSplit
      agentStatus
      zjTabnames
    ];

    xdg.configFile = {
      "zellij/config.kdl".source = ./config.kdl;
      "zellij/layouts/default.kdl".text = layout;
      "zellij/layouts/native.kdl".text = nativeLayout;
    };

    # Tab names for the native layout: after each prompt, and shortly
    # after a command starts (zellij then knows its foreground program)
    programs.zsh.initContent = lib.mkOrder 1460 ''
      if [[ -n "$ZELLIJ" ]]
      then
        __zj_tabnames_precmd() { ${lib.getExe zjTabnames} &>/dev/null &! }
        __zj_tabnames_preexec() { { sleep 0.3; ${lib.getExe zjTabnames} } &>/dev/null &! }
        autoload -Uz add-zsh-hook
        add-zsh-hook precmd __zj_tabnames_precmd
        add-zsh-hook preexec __zj_tabnames_preexec
      fi
    '';
    xdg.dataFile.${agentbarRel}.source = agentbarBuild;

    home.activation = {
      # The plugin draws only with its permissions; grant them up front
      # (zellij keys them by the plugin's path), dropping the entries of
      # builds that were loaded from the store
      zellijAgentbarPermissions = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        perms="${config.xdg.cacheHome}/zellij/permissions.kdl"
        run mkdir -p "$(dirname "$perms")"
        tmp=$(mktemp)
        ${lib.getExe pkgs.gawk} -v stable=${lib.escapeShellArg ''"${agentbar}" {''} '
          $0 == stable || /^"\/nix\/store\/[^"]*-zellij-agentbar-[^"]*" \{/ { skip = 1 }
          !skip { print }
          /^\}/ { skip = 0 }
        ' "$perms" > "$tmp" 2>/dev/null || true
        printf '"%s" {\n' ${lib.escapeShellArg agentbar} >> "$tmp"
        printf '    %s\n' ${lib.escapeShellArgs agentbarPermissions} >> "$tmp"
        printf '}\n' >> "$tmp"
        if ! cmp -s "$tmp" "$perms"
        then
          run install -m 0644 "$tmp" "$perms"
        fi
        rm -f "$tmp"
      '';

      # Running sessions keep the plugin they loaded: reload it in each of
      # them when the build changed
      zellijAgentbarReload =
        lib.hm.dag.entryAfter
          [
            "linkGeneration"
            "zellijAgentbarPermissions"
          ]
          ''
            state="${config.xdg.stateHome}/zellij-agentbar/loaded"
            if [[ "$(cat "$state" 2>/dev/null)" != ${lib.escapeShellArg agentbarBuild} ]]
            then
              if [[ -z "''${XDG_RUNTIME_DIR:-}" && -d "/run/user/$(id -u)" ]]
              then
                export XDG_RUNTIME_DIR="/run/user/$(id -u)"
              fi
              { ${lib.getExe pkgs.zellij} list-sessions --no-formatting 2>/dev/null || true; } |
                ${lib.getExe pkgs.gawk} '!/EXITED/ { print $1 }' |
                while read -r session
                do
                  run ${lib.getExe' pkgs.coreutils "timeout"} 5 \
                    ${lib.getExe pkgs.zellij} --session "$session" pipe --name agentbar -- reload \
                    </dev/null >/dev/null 2>&1 || true
                done
              run mkdir -p "$(dirname "$state")"
              if [[ -z "''${DRY_RUN:-}" ]]
              then
                printf '%s\n' ${lib.escapeShellArg agentbarBuild} > "$state"
              fi
            fi
          '';
    };
  };
}
