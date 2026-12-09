# Patch bundle consumed by ../noctalia.nix at explicit positions so the
# original interleaving with feature patches is preserved.
# Reviewed 2026-12-09 against Noctalia v5.7.0. Dropped the sharp-image patch:
# upstream now decodes images at their drawn size (230768446). The keyboard and
# capture code is still uncorrected upstream. These are local fixes with no
# upstream issue recorded yet. Remove each when the pinned source implements the
# corresponding correction.
{
  keyboardAndCapture = [
    # Select the physical main keyboard and recover its layout after IPC startup.
    ../patches/noctalia/0005-hyprland-main-keyboard-layout.patch

    # Do not show a layout-change OSD before the initial layout is known.
    ../patches/noctalia/0006-keyboard-layout-osd-prime.patch

    # Avoid transforming an already output-transformed screencopy frame twice.
    ../patches/noctalia/0007-screencopy-transformed-dimensions.patch
  ];
}
