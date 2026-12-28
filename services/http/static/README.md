# Blob archive listing

This directory contains the custom Fancyindex header, footer, stylesheet, and
browser script served by the static blobs vhost.

The script turns the server's table into a small file manager: a folder tree
on the left that opens along the current path, the current folder as a
sortable table, and a details pane with a preview, download and copy actions.
It fetches the Fancyindex pages of the other folders and reads their tables,
so there is no API to maintain, and every folder keeps its own URL. Folders
with their own index page, and `/private/` when signed out, open as normal
pages.

The tree and details widths can be dragged (double-click resets them); the
browser remembers them.

The button next to the filter switches between large icons (the default) and
the list; the browser remembers it. The icon view is the same table laid out as tiles, with
its drawings from `artHtml()`.

Right click opens a menu for files, folders and the empty area (Shift + right
click keeps the browser's own). File type icons and colours come from the
`types` table in `fancyindex.js` and the `--t-*` variables in `fancyindex.css`.

`/private/` needs a sign-in with Kanidm (its own `blobs` client, see
`../blobs-auth.nix`), or Basic Auth for command line clients. The button in the
top bar signs in and out. A lock marks the folder (`protectedPath` in
`fancyindex.js`).

Without JavaScript, the generated table stays usable with the same colours.
