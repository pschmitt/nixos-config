{ final }:
{
  # gnustep-base fails its configure check for -fconstant-string-class, which
  # breaks unar and with it the FaceTime HD firmware from enableAllFirmware on
  # every x86_64 host. Use the stable release's build of the same version.
  # https://github.com/NixOS/nixpkgs/issues/607173. Remove when gnustep-base builds.
  # Last reviewed 2026-12-25 against nixpkgs cdaea047fcab9e534ffff5011e32872ec500665d.
  inherit (final.stable) unar;
}
