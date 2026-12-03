# openstack-cloud-info: lists the clouds of clouds.yaml, previews what is in
# one (servers, DNS zones, buckets; cached), and picks one in a TUI. The
# zsh `osp` function uses it to switch $OS_CLOUD.
{ pkgs, ... }:
let
  openstack-cloud-info = pkgs.writers.writePython3Bin "openstack-cloud-info" {
    libraries = with pkgs.python3Packages; [
      openstacksdk
      pyyaml
      textual
    ];
    flakeIgnore = [
      "E501"
      "W503"
    ];
  } (builtins.readFile ./scripts/openstack-cloud-info.py);
in
{
  home.packages = [ openstack-cloud-info ];
}
