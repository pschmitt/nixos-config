{
  lib,
  pkgs,
  ...
}:
{
  home.packages = [ pkgs.zsh-completions ];
  programs.zsh.localConfig.fpath = lib.mkOrder 510 [
    "${pkgs.zsh-completions}/share/zsh/site-functions"
  ];
}
