{ prev }:
{
  # pythonMetadataCheckPhase fails: the project calls itself timewsync, not
  # timew-sync-client. Local fix, no nixpkgs issue found. Remove when nixpkgs renames it.
  # Last reviewed 2026-12-25 against nixpkgs cdaea047fcab9e534ffff5011e32872ec500665d.
  timew-sync-client = prev.timew-sync-client.overridePythonAttrs { pname = "timewsync"; };
}
