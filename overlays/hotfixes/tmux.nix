{ prev }:
{
  # tmux 3.8 pins status drags to their starting tab, so window tabs cannot
  # be reordered. Backport upstream commit 3e9f49f, which targets the current
  # pointer position and keeps status drags out of pane bindings.
  # Remove when nixpkgs includes https://github.com/tmux/tmux/commit/3e9f49f.
  # Last reviewed 2026-12-24 against nixpkgs
  # 23bf3288d87fd6d46b0f2ef6e7050b770839f5d6 (tmux 3.8). The 3.8a release
  # does not have it either: server-client.c still reads mouse_drag_x.
  tmux = prev.tmux.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ../patches/tmux/status-drag-targeting.patch ];
  });
}
