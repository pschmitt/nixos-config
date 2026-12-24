{ prev }:
{
  # mkstemp creates 0600 files, which the publish step keeps: Grimmory, which
  # shares the library, then cannot read the downloads. Local fix, not reported
  # upstream. Remove when shelfmark publishes group-readable files by itself.
  # Last reviewed 2026-12-24 against nixpkgs
  # 23bf3288d87fd6d46b0f2ef6e7050b770839f5d6 (shelfmark 1.8.0).
  shelfmark = prev.shelfmark.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace shelfmark/download/fs.py \
        --replace-fail 'run_blocking_io(os.close, fd)
          return Path(temp_path)' 'run_blocking_io(os.fchmod, fd, 0o664)
          run_blocking_io(os.close, fd)
          return Path(temp_path)'
    '';
  });
}
