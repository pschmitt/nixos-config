{ prev }:
let
  inherit (prev) lib;
  ffmpeg = prev.ffmpeg_8-full;
  redundantPatch = "A26-avformat-movenc-fix-mov_create_dvd_sub_decoder_speci";
in
{
  # HandBrake adds its own patches to FFmpeg. FFmpeg 8.1.4 already contains A26,
  # so patchPhase stops at it, which also breaks Tdarr. Leave only that one out.
  # No nixpkgs issue found. Remove when nixpkgs drops the patch.
  # Last reviewed 2026-12-25 against nixpkgs cdaea047fcab9e534ffff5011e32872ec500665d.
  handbrake = prev.handbrake.override {
    ffmpeg_8-full = ffmpeg // {
      overrideAttrs =
        f:
        (ffmpeg.overrideAttrs f).overrideAttrs (old: {
          patches = lib.filter (patch: !lib.hasInfix redundantPatch (toString patch)) old.patches;
        });
    };
  };
}
