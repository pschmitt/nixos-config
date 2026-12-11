{
  config,
  lib,
  pkgs,
  ...
}:
{
  options.programs.zsh.yupngo.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Whether to install the yupngo alias (update, then power off).";
  };

  config = {
    home.packages = [ pkgs.yup ];

    programs.zsh = {
      shellAliases = {
        y = "nix search nixpkgs";
        yupngo = lib.mkIf config.programs.zsh.yupngo.enable "yup --poweroff";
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
  };
}
