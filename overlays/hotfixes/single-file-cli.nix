{ final }:
{
  # 1.1.49 fails its check under nodejs 26: "require is not defined in ES
  # module scope". Use the stable release's build of the same version. No nixpkgs
  # issue found. Remove when the unstable single-file-cli builds.
  # Last reviewed 2026-12-25 against nixpkgs cdaea047fcab9e534ffff5011e32872ec500665d.
  inherit (final.stable) single-file-cli;
}
