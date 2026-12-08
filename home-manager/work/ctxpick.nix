# ctxpick: picks a Kubernetes context (`kc`) or an OpenStack cloud (`osp`) in
# one TUI, with a cached preview of what is in it (nodes, pods and namespaces;
# servers, DNS zones and buckets). The zsh functions do the switching.
{ pkgs, ... }:
let
  unwrapped = pkgs.writers.writePython3Bin "ctxpick" {
    libraries = with pkgs.python3Packages; [
      openstacksdk
      pyyaml
      rich
      setproctitle
      textual
    ];
    flakeIgnore = [
      "E501"
      "W503"
    ];
  } (builtins.readFile ./scripts/ctxpick.py);
  # A devshell's PYTHONPATH (another Python version's site-packages) would
  # shadow our libraries and crash the import of textual.
  ctxpick = pkgs.symlinkJoin {
    name = "ctxpick";
    paths = [ unwrapped ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/ctxpick --unset PYTHONPATH --unset PYTHONHOME
    '';
  };
in
{
  home.packages = [ ctxpick ];
}
