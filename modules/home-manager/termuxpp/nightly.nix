{ pkgs, ... }:
let
  maintenance = pkgs.writeShellApplication {
    name = "termuxpp-nightly-update";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
      pkgs.jq
      pkgs.mani
      pkgs.openssh
      pkgs.util-linux
    ];
    text = builtins.readFile ./scripts/nightly-update.sh;
  };
in
{
  imports = [ ./native-files.nix ];

  home.packages = [
    maintenance
    (pkgs.runCommand "termuxpp-nightly-completions" { nativeBuildInputs = [ pkgs.installShellFiles ]; }
      ''
        installShellCompletion --cmd termuxpp-nightly-update \
          --bash ${./completions/nightly.bash} \
          --zsh ${./completions/nightly.zsh} \
          --fish ${./completions/nightly.fish}
      ''
    )
  ];
}
