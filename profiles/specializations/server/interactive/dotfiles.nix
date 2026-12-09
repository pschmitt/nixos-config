{
  lib,
  pkgs,
  ...
}:
let
  duplicateTerminfo = pkgs.pkgsBuildBuild.rxvt-unicode-unwrapped-emoji.terminfo;
in
{
  imports = [
    ./dotfiles/bash.nix
    ./dotfiles/shell.nix
    ./dotfiles/starship.nix
    ./dotfiles/zsh.nix
  ];

  # NixOS installs the same two rxvt entries from the standard and emoji
  # variants. Keep the standard output until nixpkgs drops the duplicate.
  options.environment.systemPackages = lib.mkOption {
    apply = lib.filter (
      pkg: pkg.name != duplicateTerminfo.name || pkg.outPath != duplicateTerminfo.outPath
    );
  };

  config = {
    environment.enableAllTerminfo = true;

    programs = {
      gnupg.agent.enableSSHSupport = lib.mkForce false;
      ssh.startAgent = true;
    };
  };
}
