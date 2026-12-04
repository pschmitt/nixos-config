{ lib, pkgs, ... }:
{
  home.packages = [ pkgs.yup ];

  programs.zsh = {
    shellAliases = {
      y = "nix search nixpkgs";
      yupngo = "yup --poweroff";
      yupnc = "yup --update --print-build-logs";
    };

    initContent = lib.mkOrder 1150 ''
      # Usage: ync PACKAGE... -- a shell with these nixpkgs packages
      ync() {
        if (( $# == 0 ))
        then
          print -ru2 -- 'Usage: ync PACKAGE...'
          return 2
        fi
        nix shell "''${@/#/nixpkgs#}"
      }
    '';
  };
}
