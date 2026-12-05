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
  # zjstatus is not in nixpkgs; the release ships the plugin as wasm
  zjstatusVersion = "0.25.0";
  zjstatus = pkgs.fetchurl {
    url = "https://github.com/dj95/zjstatus/releases/download/v${zjstatusVersion}/zjstatus.wasm";
    sha256 = "1zmqhzpqqhsz7smzm1bxxzhw7rhz4h3kkhzsr441jvp536rflb18";
  };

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

  load1 = pkgs.writeShellScript "zjstatus-load1" ''
    read -r load _ </proc/loadavg
    printf '%s\n' "$load"
  '';

  # Like the tmux status-left: the session name, unless it is main
  sessionLabel = pkgs.writeShellScript "zjstatus-session" ''
    if [[ "''${ZELLIJ_SESSION_NAME:-main}" != "main" ]]
    then
      printf '%s ' "$ZELLIJ_SESSION_NAME"
    fi
  '';

  # The same colors and host alias as the tmux status line
  fg = "#4c4d4e";
  hostColor = config.dotfiles.promptColor;
  hostAlias =
    if config.dotfiles.promptHostAlias != null then config.dotfiles.promptHostAlias else hostname;

  # Window icons by command, as in the tmux status line: the shell names its
  # tab "ICON COMMAND". Entries with an agent match the wrapper's name.
  windowIcons = import ../tmux/window-icons.nix;
  iconTable = lib.concatStringsSep " " (
    lib.unique (
      lib.concatMap (
        entry:
        map (key: "[${lib.escapeShellArg key}]=${lib.escapeShellArg entry.icon}") (
          if entry ? agent then [ entry.agent ] else entry.commands
        )
      ) windowIcons.icons
    )
  );

  layout = ''
    layout {
        default_tab_template {
            children
            pane size=1 borderless=true {
                plugin location="file:${zjstatus}" {
                    format_left   "{mode}#[fg=#D08770]{command_session}#[fg=${hostColor}]${hostAlias} {tabs}"
                    format_center ""
                    format_right  "#[fg=${fg}]{command_load} · {datetime} "
                    format_space  ""

                    border_enabled  "false"
                    hide_frame_for_single_pane "false"

                    mode_normal        ""
                    mode_tmux          "#[bg=#81A1C1,fg=#2E3440] ^A #[default] "
                    mode_scroll        "#[bg=#EBCB8B,fg=#2E3440] COPY #[default] "
                    mode_search        "#[bg=#EBCB8B,fg=#2E3440] COPY #[default] "
                    mode_enter_search  "#[bg=#EBCB8B,fg=#2E3440] SEARCH #[default] "
                    mode_rename_tab    "#[bg=#88C0D0,fg=#2E3440] RENAME #[default] "
                    mode_rename_pane   "#[bg=#88C0D0,fg=#2E3440] RENAME #[default] "
                    mode_session       "#[bg=#B48EAD,fg=#2E3440] SESSION #[default] "

                    tab_normal              "#[fg=${fg}] {name} "
                    tab_active              "#[fg=#72c03d,bold] {name} {fullscreen_indicator}"
                    tab_fullscreen_indicator "🔍 "
                    tab_sync_indicator      "SYNC "

                    command_session_command    "${sessionLabel}"
                    command_session_format     "{stdout}"
                    command_session_interval   "60"
                    command_session_rendermode "static"

                    command_load_command    "${load1}"
                    command_load_format     "{stdout}"
                    command_load_interval   "5"
                    command_load_rendermode "static"

                    datetime          "{format}"
                    datetime_format   "%H:%M:%S"
                    datetime_timezone "Europe/Berlin"
                }
            }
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

  # automatic-rename: name the tab after the command of its focused pane
  programs.zsh.initContent = lib.mkOrder 1460 ''
    if [[ -n "$ZELLIJ" && -n "$ZELLIJ_PANE_ID" ]]
    then
      typeset -gA __zj_icons=( ${iconTable} )
      __zj_name_tab() {
        local name=$1
        local icon=''${__zj_icons[$name]:-${windowIcons.default}}
        {
          local tab
          tab=$(command zellij action list-panes -t -j | \
            ${lib.getExe pkgs.jq} -r --argjson id "$ZELLIJ_PANE_ID" \
              'first(.[] | select(.is_plugin == false and .id == $id and .is_focused) | .tab_id) // empty')
          [[ -n "$tab" ]] && command zellij action rename-tab -t "$tab" "$icon $name"
        } &>/dev/null &!
      }
      __zj_preexec() {
        local -a words=( ''${(z)1} )
        __zj_name_tab "''${words[1]:t}"
      }
      __zj_precmd() {
        __zj_name_tab zsh
      }
      autoload -Uz add-zsh-hook
      add-zsh-hook preexec __zj_preexec
      add-zsh-hook precmd __zj_precmd
    fi
  '';
}
