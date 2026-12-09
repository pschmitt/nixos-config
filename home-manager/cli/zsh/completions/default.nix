# Zsh completions, built at evaluation/build time into ONE store directory
# that is the first entry of fpath. See ./README.md before changing anything.
#
# - programs.zsh.localConfig.completionDirs: hand-written `_name` files
#   (`#compdef cmd...` or `#autoload` on the first line)
# - programs.zsh.localConfig.completions.<cmd>: declarations that
#   ./build-completions.py turns into `#compdef` files (as/using/values)
# - prefixAliases of kind "function": their wrappers complete as the original
#
# compinit (config/completions.nix) reads the `#compdef` lines into its dump;
# nothing is registered with compdef at startup.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.zsh.localConfig;

  entry = lib.types.submodule {
    options = {
      as = lib.mkOption {
        type = lib.types.nullOr (
          lib.types.coercedTo lib.types.str (lib.splitString " ") (lib.types.listOf lib.types.str)
        );
        default = null;
        example = "k get pod";
        description = ''
          Complete like this command line followed by the arguments typed so
          far. A string is split on spaces; use a list for words that contain
          spaces (`[ "k" "--context" " prod (rancher)" ]`).
        '';
      };
      using = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "_kubectl_contexts";
        description = "An existing completion function (from completionDirs or zsh).";
      };
      values = lib.mkOption {
        type = lib.types.nullOr (lib.types.listOf lib.types.str);
        default = null;
        example = [
          "start"
          "stop"
        ];
        description = "A fixed list of words, offered for every argument.";
      };
    };
  };

  spec = {
    dirs = map (d: "${d}") ([ ./functions ] ++ cfg.completionDirs);
    completions = lib.mapAttrs (_: e: { inherit (e) as using values; }) cfg.completions;
    prefixes = map (p: { inherit (p) from to; }) (
      lib.filter (p: p.kind == "function") cfg.prefixAliases
    );
  };

  tree =
    pkgs.runCommand "zsh-completions"
      {
        nativeBuildInputs = [
          pkgs.python3
          config.programs.zsh.package
        ];
        spec = builtins.toJSON spec;
        passAsFile = [ "spec" ];
      }
      ''
        python3 ${./build-completions.py} "$specPath" $out
        # Every file must parse: a syntax error would only show at <TAB>.
        for f in $out/_*
        do
          zsh -fn "$f" || { echo "zsh: syntax error in $(basename "$f")" >&2; exit 1; }
        done
      '';
in
{
  imports = [ ./commands.nix ];

  options.programs.zsh.localConfig = {
    completionDirs = lib.mkOption {
      type = lib.types.listOf lib.types.path;
      default = [ ];
      description = ''
        Directories (or packages' share/zsh/site-functions) of hand-written
        completion functions: every `_name` file in them goes into the
        completion directory. A name in two directories fails the build.
      '';
    };
    completions = lib.mkOption {
      type = lib.types.attrsOf entry;
      default = { };
      example = lib.literalExpression ''
        {
          "kubectl::pod-env".as = "k get pod";
          "kubectl::config-file".using = "_kubectl_contexts";
          "hass::reload".values = [ "automation" "script" ];
        }
      '';
      description = ''
        Completions for local functions, aliases and commands, generated at
        build time. Set exactly one of `as`, `using` or `values` per command.
        An alias completes as what it expands to and needs no entry.
      '';
    };
    completionTree = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      internal = true;
      default = tree;
      description = "The generated completion directory (first fpath entry).";
    };
  };

  config.assertions = [
    {
      # Everything goes through the options above, into one directory.
      assertion = !lib.any (lib.hasPrefix "zsh/completions/") (lib.attrNames config.xdg.configFile);
      message = ''
        zsh: completions are no longer files in ~/.config/zsh/completions. Add
        a completion dir or declaration under programs.zsh.localConfig
        (home-manager/cli/zsh/completions/README.md).
      '';
    }
  ];
}
