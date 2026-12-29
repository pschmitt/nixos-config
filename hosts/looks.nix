# The `dotfiles` options (prompt color, alias, icon) of every host that sets a
# prompt color, by host name: for programs that show other hosts too. Hosts
# declare them in prompt.nix or host.nix; modules that are functions are skipped
# (they need module args).
{ lib }:
let
  hostDotfiles =
    host:
    lib.findFirst (d: d ? promptColor) null (
      map
        (
          f:
          let
            path = ./. + "/${host}/${f}";
            mod = if builtins.pathExists path then import path else { };
          in
          if builtins.isFunction mod then { } else mod.dotfiles or { }
        )
        [
          "prompt.nix"
          "host.nix"
        ]
    );
  hosts = builtins.attrNames (lib.filterAttrs (_: t: t == "directory") (builtins.readDir ./.));
in
lib.filterAttrs (_: d: d != null) (lib.genAttrs hosts hostDotfiles)
