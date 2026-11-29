{
  inputs,
  ...
}:
{
  imports = [ inputs.nixvim.homeModules.nixvim ];

  programs.nixvim = {
    enable = true;
    # Our pkgs: overlays (e.g. the TermuxPP neovim patch) and allowUnfree
    # (copilot-language-server)
    nixpkgs.useGlobalPackages = true;
    imports = [ ./nixvim ];
  };
}
