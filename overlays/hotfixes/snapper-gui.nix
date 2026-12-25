{ prev }:
{
  # pythonMetadataCheckPhase fails: the project calls itself snappergui, not
  # snapper-gui. Local fix, no nixpkgs issue found. Remove when nixpkgs renames it.
  # Last reviewed 2026-12-25 against nixpkgs cdaea047fcab9e534ffff5011e32872ec500665d.
  snapper-gui = prev.snapper-gui.overridePythonAttrs { pname = "snappergui"; };
}
