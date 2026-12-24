{ prev }:
{
  # kitty 0.51.1 segfaults (SI_KERNEL in update_ime_position) when a key event
  # flushes a pending click that opens an overlay window, e.g. clicking a
  # remote file:// hyperlink launches the remote_file kitten. on_key_input()
  # keeps using the Window pointer it fetched before dispatching the click,
  # after the window array may have been reallocated. Re-fetch it.
  # Reported upstream: https://github.com/kovidgoyal/kitty/issues/10953
  # Remove once upstream on_key_input() re-fetches the window after
  # send_pending_click_to_window().
  # The issue was closed on 2026-11-27, but no packaged release has the fix.
  # Last reviewed 2026-12-24 against nixpkgs-master
  # 312c8f75ae877a556ab5106edf0dbfe87f694515 (still 0.51.1).
  kitty = prev.kitty.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ../patches/kitty/kitty-key-input-stale-window.patch ];
  });
}
