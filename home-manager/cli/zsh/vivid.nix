{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.programs.vivid) activeTheme;
  vividColors = pkgs.runCommand "vivid-generate" { } ''
    mkdir -p $out
    ${pkgs.vivid}/bin/vivid generate ${activeTheme} > $out/ls_colors
  '';
  vividInitFile = pkgs.runCommand "vivid-zsh-init" { } ''
    printf 'export LS_COLORS=%q\\n' "$(<${vividColors}/ls_colors)" > $out
  '';
in
{
  home.packages = [ pkgs.vivid ];

  programs.vivid = {
    enable = true;
    activeTheme = "one-dark";
    # LS_COLORS comes from the build-time init file below, not a startup fork.
    enableZshIntegration = false;
  };

  # zsh init order: zoxide 700, vivid 701, fzf 702, direnv 703, atuin
  # 704, nix-your-shell 705 (explicit, so it does not depend on imports).
  programs.zsh.initContent = lib.mkOrder 701 ''
    if [[ -o interactive ]]
    then
      source ${vividInitFile}
    fi
  '';
}
