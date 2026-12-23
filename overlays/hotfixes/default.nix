{ final, prev }:
# Noctalia's patch bundle is applied at explicit positions by ../noctalia.nix.
# kitty.nix applies to pkgs.master (home-manager uses pkgs.master.kitty), via ../default.nix.
let
  packageOverrides = [
    (import ./android-tools.nix { inherit prev; })
    (import ./dawarich.nix { inherit prev; })
    (import ./home-assistant-cli.nix { inherit prev; })
    (import ./changedetection-io.nix { inherit final prev; })
    (import ./matrix-synapse.nix { inherit final prev; })
    (import ./mealie.nix { inherit final prev; })
    (import ./onnxruntime.nix { inherit prev; })
    (import ./redis-dawarich.nix { inherit prev; })
    (import ./segger-jlink.nix { inherit prev; })
    (import ./seerr.nix { inherit final prev; })
    (import ./shelfmark.nix { inherit final prev; })
    (import ./tmux.nix { inherit prev; })
  ];

  # Apply targeted workarounds to each Python package set.
  pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
    (import ./pysaml2.nix)
    (import ./xmlschema.nix)
  ];

  mergedPackages = builtins.foldl' (merged: overlay: merged // overlay) { } packageOverrides;
in
mergedPackages
// {
  inherit pythonPackagesExtensions;
}
