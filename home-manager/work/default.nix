{
  pkgs,
  inputs,
  ...
}:
{
  imports = [
    ./ai.nix
    ./netbox.nix
    ./browser.nix
    ./ctxpick.nix
    ./devel.nix
    ./glab.nix
    ./hashicorp.nix
    ./jcalapi.nix
    ./k8s.nix
    ./timetracking.nix
    inputs.nixos-config-private.homeManagerModules.default
  ];

  home.packages = with pkgs; [
    # acme
    acme-sh
    lego

    # azure ad etc
    stable.azure-cli
    stable.azure-cli-extensions.ad
    stable.azure-cli-extensions.fzf
    inputs.ldifj.packages.${pkgs.stdenv.hostPlatform.system}.default
    openldap

    # misc
    ipmitool
    jira-cli-go
    inputs.slack-react.packages.${pkgs.stdenv.hostPlatform.system}.slack-react
    opsgenie-cli
    openvpn
    # TODO drop master. once youtrack-cli reaches our nixpkgs pin
    master.youtrack-cli

    # cloud
    openstackclient-full
    openstack-rs
  ];

}
