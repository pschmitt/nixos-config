{
  config,
  lib,
  pkgs,
  ...
}:
let
  domain = config.domains.main;
  settings = {
    dialect = "uk";
    auto_sync = true;
    update_check = true;
    sync_address = "https://atuin.${domain}";
    sync_frequency = "15m";
    search_mode = "fuzzy";
  };
  atuinInitFile = pkgs.runCommand "atuin-init" { } ''
    mkdir -p $out/home
    HOME=$out/home ${pkgs.atuin}/bin/atuin init \
      --disable-ctrl-r \
      --disable-up-arrow \
      zsh > $out/init.zsh
    rm -rf $out/home
  '';
in
{
  programs.atuin = {
    enable = true;
    enableZshIntegration = false; # We manage this manually below.
    forceOverwriteSettings = true;
    inherit settings;
  };

  # zsh init order: zoxide 700, vivid 701, fzf 702, direnv 703, atuin
  # 704, nix-your-shell 705 (explicit, so it does not depend on imports).
  programs.zsh.initContent = lib.mkOrder 704 ''
    if [[ -o interactive ]]
    then
      source ${atuinInitFile}/init.zsh
    fi
  '';
}
