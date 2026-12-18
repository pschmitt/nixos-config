{
  inputs,
  pkgs,
  ...
}:
let
  httpasswdPkg = pkgs.writeShellScriptBin "htpasswd" ''
    exec ${pkgs.apacheHttpd}/bin/htpasswd "$@"
  '';
in
{

  imports = [
    ./ai-memory.nix
    ./atuin-threads.nix
    ../../modules/home-manager/antigravity-hooks.nix
    ./ai.nix
    ./ai-launcher.nix
    ./android.nix
    ./ccmux.nix
    ./cloud.nix
    ./codexbar.nix
    ./concord.nix
    ./git.nix
    ../../modules/home-manager/glab.nix
    ./golang.nix
    ./iot.nix
    ./jq.nix
    ./mani.nix
    ./nix.nix
    ./nodejs.nix
    ./python.nix
    ./resume.nix
    ./rust.nix
    ./rworker.nix
    ./sh.nix
    ./tea.nix
    ./tmux-agentbar.nix
    ./tmux-harnessd.nix
    ./zsh.nix
  ];

  home.packages = with pkgs; [
    envsubst
    flarectl
    httpasswdPkg
    inotify-tools
    sqlite
    websocat

    inputs.ruamel-fmt.packages.${pkgs.stdenv.hostPlatform.system}.ruamel-fmt

    # task runners
    gnumake
    go-task
    just

    # encryption tools
    age
    sops
    ssh-to-age
  ];
}
