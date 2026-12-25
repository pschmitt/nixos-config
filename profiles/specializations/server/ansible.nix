{ pkgs, inputs, ... }:
{
  environment.systemPackages = with pkgs; [
    # Ansible's interpreter, without the HTML docs environment.systemPackages
    # would add: python 3.14.11's docs fail to build in nixpkgs (conf.py names
    # html_search_scorer relative to Doc/, sphinxHook runs one level up).
    (removeAttrs python3 [ "doc" ])
    inputs.nixos-needsreboot.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];
}
