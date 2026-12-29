# tmux-harness's own NixOS module (its docs/nix.md), as far as every host needs
# it: the web UI (./tmux-harness-web.nix) and what lets the web UIs of other
# hosts in (./tmux-harness-web-client.nix) add to it. The daemon itself is Home
# Manager's (home-manager/devel/tmux-harnessd.nix), whose user service takes the
# place of this module's.
{
  config,
  inputs,
  pkgs,
  ...
}:
{
  imports = [ inputs.tmux-harness.nixosModules.default ];

  services.tmux-harness = {
    enable = true;
    package = pkgs.tmux-harness;
    user = config.mainUser.username;
    tmuxTmpdir = null;
  };
}
