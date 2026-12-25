# Overlay review

Last review: 2026-12-24, against the top-level Nixpkgs input
(`nodes[root].inputs.nixpkgs` in `flake.lock`) at
`23bf3288d87fd6d46b0f2ef6e7050b770839f5d6`, and `nixpkgs-master` at
`312c8f75ae877a556ab5106edf0dbfe87f694515`. Next review by 2027-01-24 or with
the next Nixpkgs bump.

## Review of 2026-12-24

Removed; every package builds or substitutes unmodified in the fleet's package
set:

| Hotfix | Why it is obsolete |
|---|---|
| home-assistant-cli | The pin ships 1.0.1, which has the event loop fix |
| dawarich | The pin ships 1.24.0, the version we had pinned |
| redis-dawarich | The pin ships Redis 8.12.2, so all instances use `pkgs.redis` |
| mealie | The pin ships 3.33.0; our 3.32.0 override had become a downgrade. The proxy patch is covered by httpx-curl-cffi 0.1.7, which sets curl's `PROXY` and `NOPROXY` itself |
| shelfmark (version) | Pinned to 1.9.1 (2026-12-25) until nixpkgs has it; the file mode fix stays |
| matrix-synapse, pysaml2, xmlschema | Only for Synapse's SAML support, which we do not use. Nixpkgs marks pysaml2 broken with xmlschema 4.2 or newer and leaves it out of Synapse's checks, so nothing here can consume it |

Enabling SAML in Synapse would need the last three again (see the history of
`overlays/hotfixes/`).

Kept: android-tools, changedetection-io, kitty, noctalia, onnxruntime,
seerr, segger-jlink, shelfmark (file mode) and tmux. The evidence is in each file.

## Organization and review policy

Temporary fixes live in `overlays/hotfixes/<package>.nix`, composed explicitly
by `overlays/hotfixes/default.nix`. Noctalia's four temporary image, keyboard and
capture fixes are a patch bundle inserted at their original positions by its
own overlay. (Since the v5.7.0 bump on 2026-12-09 only the keyboard and capture
fixes remain; upstream fixed the image one.) Plugin API, caffeine, OSD and notification features remain in
`overlays/noctalia.nix`. All 19 Noctalia patches still apply to the pinned source;
the split preserves their names, order and contents.

Deliberate package integrations remain in `overlays/<package>.nix`: rbw's
upstream overlay, pytr's system-browser
selection, go-task's executable/completion rename, WireGuard's `wg-json`, and
the chosen zsh-completions source. The pytr patch is a separate patch file
instead of a large embedded Python replacement script.

The maintenance rules live in [overlays/AGENTS.md](../overlays/AGENTS.md).
Review fixes on every relevant input update and at least monthly. Resolve the actual input graph before testing removals. Prefer
removal only after a failing reproducer or build passes without the workaround
under the package set used by its consumers. A passing evaluation alone is
insufficient, and a warm store must not conceal evaluation-time builds.
