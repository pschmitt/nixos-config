{ inputs, pkgs, ... }:
let
  palette = {
    primary = "#78aeed";
    on_primary = "#17212c";
    primary_container = "#394b60";
    on_primary_container = "#edf4fc";
    secondary = "#a9c8ea";
    on_secondary = "#1b2632";
    secondary_container = "#38424d";
    on_secondary_container = "#e8edf3";
    tertiary = "#a9c8ea";
    on_tertiary = "#1b2632";
    tertiary_container = "#38424d";
    on_tertiary_container = "#e8edf3";
    error = "#ffb4ab";
    on_error = "#690005";
    error_container = "#93000a";
    on_error_container = "#ffdad6";
    surface = "#1c1c1f";
    on_surface = "#f4f4f5";
    on_surface_variant = "#c6c6c9";
    surface_container_low = "#242427";
    surface_container = "#2d2d31";
    surface_container_high = "#38383c";
    surface_container_highest = "#444448";
    outline_variant = "#515155";
    shadow = "#000000";
    scrim = "#000000";
    hover = "#3d3d41";
    on_hover = "#ffffff";
  };
in
{
  imports = [ inputs.luciole.homeModules.default ];

  programs.luciole = {
    enable = true;
    settings.browser = {
      always_show_tab_bar = false;
      compact_menus = false;
      density = "comfortable";
      grid_icon_size = 160;
      show_preview = true;
      single_window = true;
    };
  };

  xdg = {
    configFile."luciole/colors.toml".source = (pkgs.formats.toml { }).generate "luciole-colors.toml" {
      colors = palette;
      dark = palette;
    };

    # Luciole is the file manager now: hide Nautilus from launchers. The
    # user-level entry shadows the packaged one (which stays around for
    # dependencies such as portals), so `nautilus` still works from a shell.
    desktopEntries."org.gnome.Nautilus" = {
      name = "Files";
      exec = "nautilus --new-window %U";
      icon = "org.gnome.Nautilus";
      terminal = false;
      noDisplay = true;
    };

    mimeApps = {
      enable = true;
      defaultApplications = {
        "inode/directory" = "dev.noctalia.luciole.desktop";
        "text/html" = "firefox.desktop";
        "x-scheme-handler/http" = "firefox.desktop";
        "x-scheme-handler/https" = "firefox.desktop";
        "x-scheme-handler/about" = "firefox.desktop";
        "x-scheme-handler/unknown" = "firefox.desktop";

        # FIXME This does not seem to work?
        "application/pdf" = "org.gnome.Evince.desktop";

        # Image viewers
        "image/jpeg" = "org.gnome.Loupe.desktop";
        "image/png" = "org.gnome.Loupe.desktop";
        "image/gif" = "org.gnome.Loupe.desktop";
        "image/bmp" = "org.gnome.Loupe.desktop";
        "image/webp" = "org.gnome.Loupe.desktop";
        "image/tiff" = "org.gnome.Loupe.desktop";
        "image/x-portable-pixmap" = "org.gnome.Loupe.desktop";
        "image/x-xbitmap" = "org.gnome.Loupe.desktop";
      };
    };
  };
}
