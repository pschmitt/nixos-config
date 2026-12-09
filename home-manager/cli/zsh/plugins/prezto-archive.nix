{
  lib,
  pkgs,
  ...
}:
{
  programs.zsh.localConfig.fpath = lib.mkOrder 500 [
    "${pkgs.zsh-prezto}/share/zsh-prezto/modules/archive/functions"
  ];
  programs.zsh.initContent = lib.mkOrder 525 ''
    autoload -Uz lsarchive
  '';
}
