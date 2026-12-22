{ final, prev }:
{
  # The deployed container uses 1.8.0. Remove this override once the update in
  # https://github.com/NixOS/nixpkgs/pull/600943 reaches our Nixpkgs pin.
  # Reviewed 2026-12-12 against f13cc2263db2091fb4650f8029eb334455cbde33.
  shelfmark = prev.shelfmark.overrideAttrs (old: rec {
    version = "1.8.0";
    src = final.fetchFromGitHub {
      owner = "calibrain";
      repo = "shelfmark";
      tag = "v${version}";
      hash = "sha256-4rgWaW1XKYvFw/UGEZEmFHUbr4Pcin/G2i4hdCLBplU=";
    };
    passthru = old.passthru // {
      frontend = old.passthru.frontend.overrideAttrs (frontend: {
        inherit src version;
        npmDeps = final.fetchNpmDeps {
          inherit src;
          inherit (frontend) sourceRoot;
          hash = "sha256-ngaPaEANDi9gRKkadGkgwWkAhJMN537RD5XhXQkRl48=";
        };
      });
    };
    pythonPath = old.pythonPath ++ [ final.python3Packages.socksio ];
    # mkstemp creates 0600 files, which the publish step keeps: Grimmory, which
    # shares the library, then cannot read the downloads.
    postPatch = (old.postPatch or "") + ''
      substituteInPlace shelfmark/download/fs.py \
        --replace-fail 'run_blocking_io(os.close, fd)
          return Path(temp_path)' 'run_blocking_io(os.fchmod, fd, 0o664)
          run_blocking_io(os.close, fd)
          return Path(temp_path)'
    '';
    installPhase =
      builtins.replaceStrings [ (toString old.passthru.frontend) ] [ (toString passthru.frontend) ]
        old.installPhase;
  });
}
