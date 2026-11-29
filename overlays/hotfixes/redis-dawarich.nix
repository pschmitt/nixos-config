{ prev }:
{
  # The pinned Redis is older than Dawarich's existing 8.12 data store.
  # Local version override; remove when the pinned Redis reaches 8.12 or newer.
  # Reviewed 2026-11-29 against nixpkgs 2786a2a72088ecf32aea5b3ec52099e6a7cff78f:
  # 8.12 builds and restores, saves, and rechecks the existing Redis snapshot.
  redis-dawarich = prev.redis.overrideAttrs (
    _finalAttrs: previousAttrs: {
      version = "8.12.0";
      src = prev.fetchFromGitHub {
        owner = "redis";
        repo = "redis";
        tag = "8.12.0";
        hash = "sha256-lCCQYTopXmSnnasD2YI3bJykJoOmGNqBVFXZAslkUcw=";
      };
      # Nixpkgs' first patch (redis c027c8e) is already present in 8.12.
      patches = builtins.tail previousAttrs.patches;
    }
  );
}
