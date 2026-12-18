{ pkgs, ... }:
{
  home.packages = with pkgs; [
    act # gh actions, locally
    diff-so-fancy
    gh
    git-crypt # edge/infrastructure and other git-crypt repos
    git-extras
  ];
}
