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
    # Never record commands that carry a password as an argument or on the
    # same line: history is synced to every host and readable by agents.
    history_filter = [
      ''\brbw\s+unlock\b.*(--stdin|<<<)''
      ''\badb::type\s''
    ];
    # Threads: the daemon captures coding-agent conversations (Claude Code,
    # Codex, opencode, ...) into the record store, which syncs them E2E
    # encrypted through our server like shell history. `atuin resume` picks
    # one up on any host. Ctrl-T stays with fzf (the init script is
    # generated without our config anyway).
    bind_ai_resume = false;
    threads.enabled = true;
    # Self-hosted: never send MCP feedback to Atuin Hub.
    mcp.feedback = false;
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
  programs = {
    atuin = {
      enable = true;
      enableZshIntegration = false; # We manage this manually below.
      forceOverwriteSettings = true;
      inherit settings;
      daemon.enable = true;
    };

    # Lets agents search and read synced threads.
    mcp.servers.atuin = lib.mkIf config.programs.mcp.enable {
      command = lib.getExe config.programs.atuin.package;
      args = [ "mcp" ];
    };

    # zsh init order: zoxide 700, vivid 701, fzf 702, direnv 703, atuin
    # 704, nix-your-shell 705 (explicit, so it does not depend on imports).
    zsh.initContent = lib.mkOrder 704 ''
      if [[ -o interactive ]]
      then
        source ${atuinInitFile}/init.zsh
      fi
    '';
  };
}
