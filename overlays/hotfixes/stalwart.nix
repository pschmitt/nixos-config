{ prev }:
let
  # migrate_v016 is a bare script with no Python project metadata, so there is
  # no pname that pythonMetadataCheckPhase could accept.
  python3Packages = prev.python3Packages // {
    buildPythonApplication =
      args: prev.python3Packages.buildPythonApplication (args // { dontCheckPythonMetadata = true; });
  };
in
{
  # stalwart_0_16 links in the helper script migrate_v016, whose build fails
  # with "No package metadata was found for migrate_v016" (seen on oci-01's
  # aarch64-linux upgrade). python3Packages is used for nothing else there.
  # Local fix, no nixpkgs issue found. Remove when nixpkgs' migrate_v016 builds.
  # Last reviewed 2026-12-26 against nixpkgs cdaea047fcab9e534ffff5011e32872ec500665d.
  #
  # Upstream's release profile (fat LTO, one codegen unit) needs more than
  # 15 GB for the final crate, which stalls the 16 GB ARM runners for hours.
  # ThinLTO keeps the build within their memory. Remove when cache.nixos.org
  # serves the unmodified aarch64-linux package.
  stalwart_0_16 = (prev.stalwart_0_16.override { inherit python3Packages; }).overrideAttrs (old: {
    env = (old.env or { }) // {
      CARGO_PROFILE_RELEASE_LTO = "thin";
      CARGO_PROFILE_RELEASE_CODEGEN_UNITS = "16";
    };
  });
}
