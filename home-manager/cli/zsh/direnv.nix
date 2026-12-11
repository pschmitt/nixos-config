{ lib, pkgs, ... }:
let
  direnvInitFile = pkgs.runCommand "direnv-init" { } ''
    mkdir -p $out
    ${pkgs.direnv}/bin/direnv hook zsh > $out/init.zsh
  '';
in
{
  home.packages = [ pkgs.direnv ];

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
    silent = true;
    # The hook is generated at build time and sourced from initContent.
    enableZshIntegration = false;
  };

  # zsh init order: zoxide 700, vivid 701, fzf 702, direnv 703, atuin
  # 704, nix-your-shell 705 (explicit, so it does not depend on imports).
  programs.zsh.initContent = lib.mkOrder 703 ''
    if [[ -o interactive ]]
    then
      source ${direnvInitFile}/init.zsh
    fi
  '';

  # Our stdlib helpers (use sops, layout uv, *_password ...), formerly in yadm
  xdg.configFile = lib.mapAttrs' (
    name: _: lib.nameValuePair "direnv/lib/${name}" { source = ./direnv-lib + "/${name}"; }
  ) (builtins.readDir ./direnv-lib);
}
