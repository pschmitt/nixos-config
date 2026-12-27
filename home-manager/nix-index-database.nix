{
  inputs,
  lib,
  pkgs,
  ...
}:
{
  imports = [ inputs.nix-index-database.homeModules.nix-index ];

  programs = {
    nix-index-database.comma.enable = true;

    # The stock integration scans the full index (~2s per miss). Keep that index
    # for nix-locate, but let the command-not-found handler use the /bin-only one.
    nix-index = {
      enableBashIntegration = false;
      enableZshIntegration = false;
    };

    zsh.initContent = lib.mkOrder 710 ''
      if [[ -o interactive ]]
      then
        source ${
          inputs.nix-index-database.packages.${pkgs.stdenv.hostPlatform.system}.nix-index-with-small-db
        }/etc/profile.d/command-not-found.sh
      fi
    '';
  };
}
