{
  config,
  lib,
  pkgs,
  ...
}:
let
  bookmarks = [
    {
      uri = "file://${config.home.homeDirectory}/devel/private";
      label = "dev-p";
      icon = "code";
    }
    {
      uri = "file://${config.home.homeDirectory}/devel/work";
      label = "dev-w";
      icon = "briefcase";
    }
    {
      uri = "file://${config.home.homeDirectory}/Backups";
      label = "backups";
      icon = "database-export";
    }
    {
      uri = "file://${config.home.homeDirectory}/Documents";
      label = "documents";
      icon = "file-text";
    }
    {
      uri = "file://${config.home.homeDirectory}/Downloads";
      label = "downloads";
      icon = "download";
    }
    {
      uri = "file://${config.home.homeDirectory}/Music";
      label = "music";
      icon = "music";
    }
    {
      uri = "file://${config.home.homeDirectory}/Pictures";
      label = "pictures";
      icon = "photo";
    }
    {
      uri = "file://${config.home.homeDirectory}/Videos";
      label = "videos";
      icon = "video";
    }
    {
      uri = "file:///tmp";
      label = "tmp";
      icon = "trash";
    }
    {
      uri = "file:///mnt/data";
      label = "data";
      icon = "database";
    }
    {
      uri = "file:///mnt/fnuc";
      label = "fnuc";
      icon = "device-desktop";
    }
    {
      uri = "file:///mnt/turris";
      label = "turris";
      icon = "router";
    }
    {
      uri = "file:///mnt/ha";
      label = "ha";
      icon = "smart-home";
    }
    {
      uri = "file:///mnt/ha-dieppe";
      label = "ha-dieppe";
      icon = "beach";
    }
    {
      uri = "file:///mnt/oci-01";
      label = "oci-01";
      icon = "cloud";
      heading = "Servers";
    }
    {
      uri = "file:///mnt/rofl-10";
      label = "rofl-10";
      icon = "server";
    }
    {
      uri = "file:///mnt/rofl-11";
      label = "rofl-11";
      icon = "server-2";
    }
  ];
  bookmarkData = (pkgs.formats.json { }).generate "luciole-bookmarks.json" bookmarks;
  python = pkgs.python3.withPackages (ps: [ ps.tomlkit ]);
in
{
  gtk.enable = true;
  gtk.gtk3.bookmarks = map (bookmark: "${bookmark.uri} ${bookmark.label}") bookmarks;

  home.activation.lucioleBookmarkIcons = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    run ${lib.getExe python} ${./scripts/luciole-bookmark-icons.py} \
      ${lib.escapeShellArg "${config.xdg.stateHome}/luciole/state.toml"} \
      ${lib.escapeShellArg "${config.xdg.configHome}/gtk-3.0/bookmarks"} \
      ${bookmarkData} ${lib.getLib pkgs.glib}/lib/libglib-2.0.so.0
  '';
}
