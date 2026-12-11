# Our additions on the TermuxPP phones, on top of termuxpp's overlay
# (inputs.termuxpp.overlays.default: the guest runtime's Nixpkgs fixes).
_final: prev: {
  ssh-clipboard = prev.ssh-clipboard.overrideAttrs (old: {
    patches = old.patches ++ [ ../../pkgs/ssh-clipboard/termuxpp-backend.patch ];
  });
}
