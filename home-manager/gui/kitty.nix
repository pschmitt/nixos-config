{ lib, pkgs, ... }:
let
  # dotfiles.promptColor (and alias) of every host that sets one, for the
  # per-host tab colors in tab_bar.py. Hosts declare it in prompt.nix or
  # host.nix; skip modules that are functions (they need module args).
  hostsDir = ../../hosts;
  hostDotfiles =
    host:
    lib.findFirst (d: d ? promptColor) null (
      map
        (
          f:
          let
            path = hostsDir + "/${host}/${f}";
            mod = if builtins.pathExists path then import path else { };
          in
          if builtins.isFunction mod then { } else mod.dotfiles or { }
        )
        [
          "prompt.nix"
          "host.nix"
        ]
    );
  hostColors = lib.foldl' (
    acc: host:
    let
      d = hostDotfiles host;
    in
    if d == null then
      acc
    else
      acc
      // {
        ${host} = d.promptColor;
      }
      // lib.optionalAttrs (d.promptHostAlias or null != null) {
        ${d.promptHostAlias} = d.promptColor;
      }
  ) { } (builtins.attrNames (lib.filterAttrs (_: t: t == "directory") (builtins.readDir hostsDir)));
in
{
  xdg.configFile = {
    "kitty/tab_bar.py".source = ./kitty/tab_bar.py;
    "kitty/goto_tab_toggle.py".source = ./kitty/goto_tab_toggle.py;
    "kitty/host-colors.json".source =
      (pkgs.formats.json { }).generate "kitty-host-colors.json"
        hostColors;
  };

  programs.kitty = {
    enable = true;
    package = pkgs.master.kitty;

    themeFile = "Nord";
    font = {
      name = "ComicCode Nerd Font";
      size = 14;
    };
    settings = {
      enable_audio_bell = "no";

      # Nord background override (slightly darker than stock Nord #2E3440)
      background = "#24282F";

      allow_remote_control = "yes";
      open_url_with = "firefox";
      confirm_os_window_close = 0;

      # Don't restore the cached size/state of the last closed OS window:
      # kitty also remembers "maximized", so closing a maximized kitty made
      # every new one (eg. the F1 scratchpad) request maximize on Hyprland.
      remember_window_size = "no";

      # Allow reading and writing clipboard and primary selection, do *not* ask
      # for permission
      # https://github.com/tmux/tmux/wiki/Clipboard#terminal-support---kitty
      clipboard_control = "write-primary write-clipboard read-clipboard read-primary no-append";

      # Tab bar
      # Drawn by kitty/tab_bar.py: equal-width, centered round tabs; the glyph
      # of an ssh host tab uses that host's dotfiles.promptColor. The bar color
      # must match BAR_BG in the script.
      tab_bar_edge = "top";
      tab_bar_margin_width = 6.0;
      tab_bar_margin_height = "3.0 0.0";
      tab_bar_style = "custom";
      tab_bar_align = "left";
      tab_bar_background = "#2E2E32";
      tab_bar_margin_color = "#2E2E32";
      # The script pins this "+" pseudo-tab to the right edge
      tab_bar_show_new_tab_button = "yes";
      active_tab_font_style = "normal";
      inactive_tab_font_style = "normal";
    };
    keybindings = {
      "ctrl+page_up" = "next_tab";
      "ctrl+page_down" = "previous_tab";
      "ctrl+alt+t" = "combine | close_tab | launch --type=tab ${lib.getExe pkgs.zhj} tmux::attach";
      "ctrl+plus" = "change_font_size all +1.0";
      "ctrl+minus" = "change_font_size all -1.0";
      "ctrl+0" = "change_font_size all 0";
      "kitty_mod+p>y" = "kitten hints --type hyperlink";
      # Undo an accidental tab merge: move the focused window of a split into
      # its own tab again (the tab bar reappears with two tabs).
      "kitty_mod+alt+d" = "detach_window new-tab";
    }
    # ctrl+1..9 jump to that tab, pressing it again on that tab goes back to
    # the previously active one (ctrl+0 stays the font size reset)
    // lib.listToAttrs (
      map (n: {
        name = "ctrl+${toString n}";
        value = "kitten goto_tab_toggle.py ${toString n}";
      }) (lib.range 1 9)
    );
    extraConfig = ''
      mouse_map ctrl+left release ungrabbed mouse_handle_click link

      # Open remote file:// hyperlinks (ls --hyperlink over ssh) right away
      # instead of asking open/edit/save; see overlays/kitty.nix.
      env KITTY_REMOTE_FILE_ACTION=open
    '';
  };
}
