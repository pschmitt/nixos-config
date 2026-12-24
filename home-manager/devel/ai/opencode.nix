# OpenCode and its TUI plugins.
{
  config,
  lib,
  pkgs,
  skills,
  ...
}:
let
  agentTmuxContextHook = pkgs.agent-tmux-context-hook;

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
in
{
  programs = {
    opencode = {
      enable = true;
      package =
        if config.services.ssh-clipboard.headlessWayland then opencodeWrapped else pkgs.llm-agents.opencode;
      skills = skills.allSkills;
      context = builtins.readFile ../CONTEXT.md;
      web.enable = false;
      enableMcpIntegration = true;
    };

    resume.agents.opencode = {
      kind = "opencode";
      # The directory holding opencode.db (its data dir, cf.
      # `opencode debug paths`).
      configDir = "${config.xdg.dataHome}/opencode";
    };
  };

  xdg.configFile = {
    # OpenCode v2 plugin: the TUI part runs in the terminal that owns the
    # tmux pane (a server plugin runs in the shared service and cannot tell
    # which pane it serves).
    #
    # The plugin directory is linked as a whole, with real files inside:
    # opencode skips a plugin entry file that is itself a symlink, but
    # follows a symlinked plugin directory.
    "opencode/plugins/tmux-context".source =
      let
        tui = pkgs.replaceVars ../scripts/opencode-tmux-context/tui.ts {
          hook = lib.getExe agentTmuxContextHook;
        };
      in
      pkgs.runCommandLocal "opencode-tmux-context-plugin" { } ''
        mkdir -p $out
        cp ${../scripts/opencode-tmux-context/index.ts} $out/index.ts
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
}
