# Zsh completions, built at evaluation/build time into ONE store directory
# that is the first entry of fpath. See ./README.md before changing anything.
#
# - programs.zsh.localConfig.completionDirs: hand-written `_name` files
#   (`#compdef cmd...` or `#autoload` on the first line)
# - programs.zsh.localConfig.completions.<cmd>: declarations that
#   ./build-completions.py turns into `#compdef` files (as/using/values)
# - prefixAliases of kind "function": their wrappers complete as the original
#
# The build fails on a declaration for a name that no longer exists, and
# when a completion test (completionTests, ./test-completions.zsh) fails.
# compinit (config/completions.nix) loads a dump built here (compdump) when
# the runtime fpath is the one it was built from, else builds its own; it
# reads the `#compdef` lines, nothing is registered with compdef at startup.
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
      external = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          The command is no function file or plugin name (a program, or a
          function a plugin creates at runtime in a loop): skip the check
          that it exists.
        '';
      };
    };
  };

  testCase = lib.types.submodule {
    options = {
      expect = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Candidates that must be offered.";
      };
      reject = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Candidates that must not be offered.";
      };
    };
  };

  spec = {
    dirs = map (d: "${d}") ([ ./functions ] ++ cfg.completionDirs);
    completions = lib.mapAttrs (_: e: {
      inherit (e)
        as
        using
        values
        external
        ;
    }) cfg.completions;
    prefixes = map (p: { inherit (p) from to; }) (
      lib.filter (p: p.kind == "function") cfg.prefixAliases
    );
    names = "${cfg.knownNames}";
    inherit (cfg) noCompletion;
  };

  generated =
    pkgs.runCommand "zsh-completions-generated"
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

  # Completion tests: type each line in a zle on a pseudo-terminal, with the
  # generated files, the function digest and the stub commands
  stubs = pkgs.symlinkJoin {
    name = "zsh-completion-test-stubs";
    paths =
      lib.mapAttrsToList pkgs.writeShellScriptBin cfg.completionTestStubs ++ cfg.completionTestPackages;
  };
  testInit = pkgs.writeText "zsh-completion-test-init.zsh" ''
    unsetopt correct correct_all
    PS1='> '
    fpath=(
      ${generated}
      ${cfg.functionDigest}/fpath
      ${lib.concatMapStringsSep "\n  " lib.escapeShellArg cfg.completionTestFpath}
      $fpath
    )
    builtin autoload -Uz -w ${cfg.functionDigest}/fpath.zwc
    autoload -Uz compinit && compinit -u -D
    path=(${stubs}/bin $path)
    ${lib.concatStringsSep "\n    " (
      lib.mapAttrsToList (n: v: "export ${n}=${lib.escapeShellArg v}") cfg.completionTestEnv
    )}
  '';
  testCases = pkgs.writeText "zsh-completion-test-cases.zsh" (
    lib.concatStrings (
      lib.mapAttrsToList (line: t: ''
        lines+=(${lib.escapeShellArg line})
        expects+=(${lib.escapeShellArg (lib.concatMapStringsSep " " lib.escapeShellArg t.expect)})
        rejects+=(${lib.escapeShellArg (lib.concatMapStringsSep " " lib.escapeShellArg t.reject)})
      '') cfg.completionTests
    )
  );
  tests = pkgs.runCommand "zsh-completion-tests" { nativeBuildInputs = [ zsh ]; } ''
    export HOME=$TMPDIR
    if ! timeout 600 zsh -f ${./test-completions.zsh} ${testInit} ${testCases} > $out
    then
      cat $out
      exit 1
    fi
    cat $out
  '';

  # The fpath directory: the generated files, and a reference to the test
  # results, so the tests run (and fail the build) wherever it is built.
  tree = pkgs.runCommand "zsh-completions" { } ''
    mkdir $out
    for f in ${generated}/_* ${generated}/.missing
    do
      ln -s "$f" $out/
    done
    ${lib.optionalString (cfg.completionTests != { }) "ln -s ${tests} $out/.tests"}
  '';

  # compinit's dump, built from the fpath compinit sees at runtime: the
  # declared directories (localConfig.fpath), then what /etc/zshenv and
  # Home Manager add for each of $NIX_PROFILES. ./build-compdump.zsh writes
  # the resolved directories to `key`; config/completions.nix loads the dump
  # only when the runtime fpath resolves to the same.
  profileDirs = p: [
    "${p}/share/zsh/site-functions"
    "${p}/share/zsh/${zsh.version}/functions"
    "${p}/share/zsh/vendor-completions"
  ];
  dumpFpath =
    cfg.fpath
    ++ lib.concatMap profileDirs [
      "${config.home.homeDirectory}/.nix-profile"
      "${config.xdg.stateHome}/nix/profile"
      # /etc/profiles/per-user/<user>
      "${config.home.path}"
      "/nix/var/nix/profiles/default"
      # /run/current-system/sw
      "${config.host.systemPath}"
    ]
    ++ [ "${zsh}/share/zsh/${zsh.version}/functions" ];
  compdump = pkgs.runCommand "zsh-compdump" { nativeBuildInputs = [ zsh ]; } ''
    export HOME=$TMPDIR
    zsh -f ${./build-compdump.zsh} $out ${lib.escapeShellArgs dumpFpath}
  '';
  zsh = config.programs.zsh.package;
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
    noCompletion = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Functions left out of the coverage report (zsh::completions-missing):
        their argument cannot be completed sensibly.
      '';
    };
    completionTests = lib.mkOption {
      type = lib.types.attrsOf testCase;
      default = { };
      example = lib.literalExpression ''
        { "kubectl::pod-env ".expect = [ "pod-alpha" ]; }
      '';
      description = ''
        Command lines (as typed, before TAB) and the candidates they must
        (expect) and must not (reject) offer. Run at build time in a real
        zle (./test-completions.zsh); a failure fails the build.
      '';
    };
    completionTestStubs = lib.mkOption {
      type = lib.types.attrsOf lib.types.lines;
      default = { };
      description = ''
        Scripts on PATH while the tests run, by command name: they stand in
        for commands whose completion queries a live system (kubectl, rbw).
      '';
    };
    completionTestPackages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      example = lib.literalExpression "[ pkgs.fzf ]";
      description = ''
        Real programs on PATH while the tests run, for completers and the
        functions they call (kubectl::context-guess needs fzf).
      '';
    };
    completionTestEnv = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = lib.literalExpression ''{ IPMI_CONFIG_DIR = "''${fixtures}/ipmi"; }'';
      description = ''
        Environment of the test shell: point completers that read local
        files (configs, inventories) at fixtures.
      '';
    };
    completionTestFpath = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = lib.literalExpression ''[ "''${pkgs.kubectl}/share/zsh/site-functions" ]'';
      description = ''
        Completion directories of the packages the tests use (_kubectl, ...).
        Only what they need: home.path would build the whole profile first.
      '';
    };
    fpath = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Directories put in front of fpath (in .zshenv), in this order (use
        lib.mkOrder). Declared here instead of `fpath=(...)` in a plugin so
        that the prebuilt compinit dump knows them.
      '';
    };
    completionTree = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      internal = true;
      default = tree;
      description = "The generated completion directory (first fpath entry).";
    };
    compdump = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      readOnly = true;
      internal = true;
      default = if config.host.systemPath == null then null else compdump;
      description = ''
        The prebuilt compinit dump (zcompdump, its .zwc and key), or null
        without host.systemPath (hosts that are not NixOS).
      '';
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
