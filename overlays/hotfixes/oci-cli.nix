{ final }:
{
  # 3.99.1 requires python-dateutil < 3 and nixpkgs has 4.0.0, so the runtime
  # dependency check fails. Use the stable release's build instead of relaxing
  # it. No nixpkgs issue found. Remove when the unstable oci-cli builds.
  # Last reviewed 2026-12-25 against nixpkgs cdaea047fcab9e534ffff5011e32872ec500665d.
  inherit (final.stable) oci-cli;
}
