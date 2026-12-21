# What every Home Manager host shares, the TermuxPP phones included: the
# host-fact option modules and the portable command-line setup. Hosts with a
# full Linux userland add ./base.nix on top (see ./home.nix).
{ inputs, ... }:
{
  imports = [
    ../modules/dotfiles.nix
    ../modules/domains.nix
    ../modules/home-lan.nix
    ../modules/main-user.nix
    ./host.nix

    ./bitwarden.nix
    ./devel/nix-tools.nix
    ./nix-index-database.nix
    ./cli/bat.nix
    ./cli/fd.nix
    ./cli/git.nix
    ./cli/network-location
    ./cli/nvim
    ./cli/ripgrep.nix
    ./cli/ssh-tools.nix
    ./cli/tmux
    ./cli/workstation-tools.nix
    ./cli/zellij
    ./cli/zsh/atuin.nix
    ./cli/zsh/direnv.nix
    ./cli/zsh/vivid.nix
    ./cli/zsh/zoxide.nix
    # kc and osp (the kubectl and openstack zsh functions) pick with it.
    ./work/ctxpick.nix
    inputs.nixos-config-private.homeManagerModules.kubeconfigSnapshot
    inputs.nixos-config-private.homeManagerModules.sshClient
    inputs.nixos-config-private.homeManagerModules.zshFiles
  ];
}
