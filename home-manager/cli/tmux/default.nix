# tmux config (formerly in yadm): ./config is linked file by file into
# ~/.config/tmux, so runtime state (e.g. resurrect/) can still live there.
# Plugins replace tpm, see ./plugins.nix.
{
  config,
  hostname,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  plugins = import ./plugins.nix { inherit inputs pkgs; };

  # The status line is plain tmux formats (no #() jobs, which status-interval 1
  # would rerun every second). In conditionals, `,` and `#` need a `#`.
  hostColor =
    let
      color = config.dotfiles.promptColor;
    in
    if builtins.match "[0-9]+" color != null then "colour${color}" else color;
  hostAlias =
    if config.dotfiles.promptHostAlias != null then config.dotfiles.promptHostAlias else hostname;
  sessionLabel = "#{?#{==:#S,main},,#{?#{==:#S,bg},#[fg=##6c7570#,bold]bg ,#{?#{==:#S,scratchpad},#[fg=##8FBCBB]📔 ,#[fg=##D08770]#S }}}";

  windowIcons = import ./window-icons.nix;
  # The current window colors the icon (entry.color, hex without "#");
  # #[default] then restores window-status-current-style
  mkWindowIcon =
    colored:
    lib.foldr (
      entry: rest:
      let
        icon =
          if colored && entry ? color then "#[fg=##${entry.color}]${entry.icon}#[default]" else entry.icon;
        match = "#{m/r:^(${lib.concatStringsSep "|" entry.commands})$,#{pane_current_command}}";
        # entry.agent: the pane's @agent (set by the claude wrapper) must match too
        cond = if entry ? agent then "#{&&:${match},#{==:#{@agent},${entry.agent}}}" else match;
      in
      "#{?${cond},${icon},${rest}}"
    ) windowIcons.default windowIcons.icons;
  # The same icons for tmux-agentbar: `COMMAND[:AGENT] ICON [#COLOR]` lines
  agentbarIcons = pkgs.writeText "tmux-agentbar-icons" (
    lib.concatMapStrings (
      entry:
      lib.concatMapStrings (
        command:
        "${command}${lib.optionalString (entry ? agent) ":${entry.agent}"} ${entry.icon}${
          lib.optionalString (entry ? color) " #${entry.color}"
        }\n"
      ) entry.commands
    ) windowIcons.icons
  );

  windowIcon = mkWindowIcon false;
  windowIconCurrent = mkWindowIcon true;

  # The agent state of the window's active pane (@harness_state, which
  # tmux-harnessd writes) as a colored glyph, with a leading space; nothing
  # while idle
  agentState =
    lib.foldr
      (
        entry: rest:
        "#{?#{==:#{@harness_state},${entry.state}}, #[fg=##${entry.color}]${entry.glyph}#[default],${rest}}"
      )
      ""
      [
        {
          state = "waiting";
          glyph = "󰂚";
          color = "BF616A";
        }
        {
          state = "error";
          glyph = "󰅙";
          color = "BF616A";
        }
        {
          state = "working";
          glyph = "󰔟";
          color = "EBCB8B";
        }
        {
          state = "done";
          glyph = "󰄬";
          color = "A3BE8C";
        }
        {
          state = "idle";
          glyph = "";
          color = "6C7086";
        }
      ];
  # Full: "INDEX ICON NAME STATE"; compact (@status-compact, prefix C-e):
  # "INDEX ICON STATE"
  windowFormat = icon: "#I ${icon}#{?#{@status-compact},, #W}${agentState}";

  # Saves the windows and the Claude Code/Codex sessions in them; restores
  # them (resuming each conversation) after a reboot
  tmuxAgents = pkgs.writeShellApplication {
    name = "tmux-agents";
    runtimeInputs = with pkgs; [
      coreutils
      diffutils
      findutils
      gawk
      gnugrep
      gnused
      jq
      procps
      tmux
      util-linux
    ];
    text = builtins.readFile ./scripts/tmux-agents.sh;
  };

  # $TMUX_PLUGIN_MANAGER_PATH with tpm's directory names
  pluginDir = pkgs.linkFarm "tmux-plugins" (
    map (p: {
      inherit (p) name;
      path = dirOf p.plugin.rtp;
    }) plugins
  );
in
{
  home.packages = [
    tmuxAgents
    # agbctl, tmux-agb: the sidebar's CLI
    pkgs.tmux-agentbar
  ];

  # Snapshots every few minutes cover unplanned reboots too; unchanged
  # layouts are not written again, and restore picks the last pre-boot one.
  systemd.user = {
    services.tmux-agents-save = {
      Unit.Description = "Snapshot tmux windows and agent sessions";
      Service = {
        Type = "oneshot";
        ExecStart = "${lib.getExe tmuxAgents} save --quiet";
      };
    };
    timers.tmux-agents-save = {
      Unit.Description = "Snapshot tmux windows and agent sessions periodically";
      Timer = {
        OnBootSec = "5min";
        OnUnitActiveSec = "5min";
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };

  # Mouse scrolling in less, man and bat inside tmux
  programs.zsh.initContent = lib.mkOrder 1450 ''
    if [[ -n "$TMUX" ]]
    then
      export PAGER="less --RAW-CONTROL-CHARS --quit-if-one-screen --mouse"
      export BAT_PAGER="$PAGER" MANPAGER="$PAGER"
    fi
  '';

  # Running tmux servers keep their old status formats and bindings, which
  # may call scripts the switch just removed: reload them.
  home.activation.reloadTmux = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    for socket in "''${TMUX_TMPDIR:-/tmp}/tmux-$(id -u)"/* "''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/tmux-$(id -u)"/*
    do
      [[ -S "$socket" ]] || continue
      # A server that does not answer (a hung test server) must not hold up the activation
      run ${lib.getExe' pkgs.coreutils "timeout"} 10 ${lib.getExe pkgs.tmux} -S "$socket" source-file ${lib.escapeShellArg "${config.xdg.configHome}/tmux/tmux.conf"} 2>/dev/null || true
    done
  '';

  xdg = {
    configFile = {
      "tmux" = {
        source = ./config;
        recursive = true;
      };
      # Sourced first by config/tmux.conf: the paths Home Manager knows
      "tmux/env.conf".text = ''
        %if #{==:#{TMPDIR},}
        TMPDIR=/tmp
        %else
        TMPDIR="$TMPDIR"
        %endif
        setenv -gF TMPDIR "#{TMPDIR}"

        setenv -g XDG_CACHE_HOME ${lib.escapeShellArg config.xdg.cacheHome}
        setenv -g XDG_CONFIG_HOME ${lib.escapeShellArg config.xdg.configHome}
        setenv -g XDG_DATA_HOME ${lib.escapeShellArg config.xdg.dataHome}
        setenv -g TMUX_CONFIG_HOME ${lib.escapeShellArg "${config.xdg.configHome}/tmux"}
        setenv -g TMUX_BIN_HOME ${lib.escapeShellArg "${config.xdg.configHome}/tmux/bin"}
        setenv -g TMUX_PLUGIN_MANAGER_PATH ${lib.escapeShellArg "${config.xdg.dataHome}/tpm"}
        TMUX_CONFIG_HOME=${lib.escapeShellArg "${config.xdg.configHome}/tmux"}
        TMUX_BIN_HOME=${lib.escapeShellArg "${config.xdg.configHome}/tmux/bin"}
        setenv -gF TMUX_VERSION '#{version}'

        # We *always* want completions in tmux sessions
        setenv -gr NO_COMPLETIONS
      '';
      # Sourced by config/tmux.conf before the plugins (prefix_highlight
      # rewrites status-right).
      "tmux/status.conf".text = ''
        set -g status-left " ${sessionLabel}#[fg=${hostColor}]${hostAlias} "
        set -g status-right "#{prefix_highlight} #{@load1} · %H:%M:%S "
        set -g window-status-format "${windowFormat windowIcon}"
        set -g window-status-current-format " ${windowFormat windowIconCurrent} #{?window_zoomed_flag,🔍 ,}"
        bind C-e set -F @status-compact "#{?@status-compact,,1}"

        # The load average, from one loop per server (it ends with the server)
        # instead of a script per second
        if -F "#{!:#{@load1-updater}}" {
          set -g @load1-updater 1
          run-shell -b 'while read -r load _ </proc/loadavg && tmux set -g @load1 "$load"; do sleep 5; done'
        }
      '';
      # Sourced last by config/tmux.conf: a starting server restores the
      # windows and agent sessions from before the reboot (once per boot,
      # see tmux-agents autorestore). Config reloads skip it.
      "tmux/agents.conf".text = ''
        if -F "#{!:#{@tmux-agents-autorestore}}" {
          set -g @tmux-agents-autorestore 1
          run-shell -b ${lib.escapeShellArg "${lib.getExe tmuxAgents} autorestore"}
        }
      '';
      # tmux-agentbar reads its options when it loads. Hidden until prefix e
      # shows it (compact; prefix E switches to the full column); while it
      # shows the windows, tmux's own status line is hidden.
      "tmux/plugins-nix.conf".text = ''
        set -g @agb-default-mode hidden
        if -F '#{==:#{@agb-last-mode},}' { set -g @agb-last-mode compact }
        set -g @agb-hide-status on
        set -g @agb-icons ${agentbarIcons}
      ''
      + lib.concatMapStrings (p: ''
        run-shell ${lib.escapeShellArg "${pluginDir}/${p.name}/${baseNameOf p.plugin.rtp}"}
      '') plugins;
    };
    dataFile."tpm".source = pluginDir;
  };
}
