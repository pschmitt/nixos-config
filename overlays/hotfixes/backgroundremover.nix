{ final }:
{
  # moviepy fails test_read_transparent_video with the new ffmpeg (OSError while
  # parsing `ffmpeg -i`), and this tool works on such videos. Use the stable
  # release's build instead of skipping the test. No nixpkgs issue found. Remove
  # when the unstable moviepy builds.
  # Last reviewed 2026-12-25 against nixpkgs cdaea047fcab9e534ffff5011e32872ec500665d.
  inherit (final.stable) backgroundremover;
}
