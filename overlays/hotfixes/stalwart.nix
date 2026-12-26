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
  stalwart_0_16 = prev.stalwart_0_16.override { inherit python3Packages; };
}
