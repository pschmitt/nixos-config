{ final, prev }:
let
  version = "1.9.1";
  src = final.fetchFromGitHub {
    owner = "calibrain";
    repo = "shelfmark";
    tag = "v${version}";
    hash = "sha256-igIsOlDLcJ5jlfgDFIYYGjg2z7xMJ0erxW9T3P+W1/M=";
  };
  frontend = prev.shelfmark.frontend.overrideAttrs {
    inherit version src;
    npmDeps = final.fetchNpmDeps {
      inherit src;
      name = "shelfmark-frontend-${version}-npm-deps";
      sourceRoot = "${src.name}/src/frontend";
      hash = "sha256-fnb/mIhhlS5ZGMQC9etE6jiNEOSIIy5RPXiroLR+4dw=";
    };
  };
in
{
  # Version pin: 1.9.x keeps Direct Download (OceanofPDF) usable after Anna's
  # Archive shut down and closes GHSA-x8vg-ww2p-5mpv and GHSA-6rw4-fgqx-8869.
  # Remove when nixpkgs ships 1.9.1 or later.
  #
  # File mode: mkstemp creates 0600 files, which the publish step keeps:
  # Grimmory, which shares the library, then cannot read the downloads. Local
  # fix, not reported upstream. Remove when shelfmark publishes group-readable
  # files by itself.
  #
  # Last reviewed 2026-12-25 against nixpkgs
  # 23bf3288d87fd6d46b0f2ef6e7050b770839f5d6 (shelfmark 1.8.0).
  shelfmark = prev.shelfmark.overrideAttrs (old: {
    inherit version src;
    passthru = old.passthru // {
      inherit frontend;
    };
    postPatch = (old.postPatch or "") + ''
      substituteInPlace shelfmark/download/fs.py \
        --replace-fail 'run_blocking_io(os.close, fd)
          return Path(temp_path)' 'run_blocking_io(os.fchmod, fd, 0o664)
          run_blocking_io(os.close, fd)
          return Path(temp_path)'
    '';
    postInstall = (old.postInstall or "") + ''
      ln -sfn ${frontend} $out/libexec/frontend-dist
    '';
  });
}
