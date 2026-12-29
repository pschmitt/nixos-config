{ final, prev }:
# Noctalia's patch bundle is applied at explicit positions by ../noctalia.nix.
# kitty.nix applies to pkgs.master (home-manager uses pkgs.master.kitty), via ../default.nix.
let
  packageOverrides = [
    (import ./android-tools.nix { inherit prev; })
    (import ./backgroundremover.nix { inherit final; })
    (import ./changedetection-io.nix { inherit final prev; })
    (import ./handbrake.nix { inherit prev; })
    (import ./karakeep.nix { inherit final prev; })
    (import ./oci-cli.nix { inherit final; })
    (import ./onnxruntime.nix { inherit prev; })
    (import ./segger-jlink.nix { inherit prev; })
    (import ./seerr.nix { inherit final prev; })
    (import ./shelfmark.nix { inherit final prev; })
    (import ./single-file-cli.nix { inherit final; })
    (import ./snapper-gui.nix { inherit prev; })
    (import ./stalwart.nix { inherit prev; })
    (import ./taskwarrior3.nix { inherit final prev; })
    (import ./timew-sync-client.nix { inherit prev; })
    (import ./tmux.nix { inherit prev; })
    (import ./unar.nix { inherit final; })
  ];
in
builtins.foldl' (merged: overlay: merged // overlay) { } packageOverrides
