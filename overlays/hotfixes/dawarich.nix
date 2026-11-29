{ prev }:
{
  # The pinned nixpkgs has 1.21, older than the deployed 1.24 container.
  # Local version override; remove when nixpkgs includes Dawarich >= 1.24.
  # Ruby overrides come from nixpkgs-master 03b2862e40f53fe61736bb1e7df9099102354e66
  # (1.23); 1.24 adds only the development gem parallel_tests to that lockfile.
  # Reviewed 2026-11-29 against nixpkgs 2786a2a72088ecf32aea5b3ec52099e6a7cff78f;
  # 1.24 builds and its native web and Sidekiq services pass a NixOS smoke test.
  dawarich = prev.dawarich.override {
    sources = {
      version = "1.24.0";
      hash = "sha256-b906XfhCV563gOaUuGn31NaaLkY7MaOoHKC4Kf+b4n8=";
      npmHash = "sha256-6UEB+hAHELI5c3Yqq1P/qCyw9Lv8QBGNX+PCnOBm7A8=";
    };
    gemset =
      import (prev.path + "/pkgs/by-name/da/dawarich/gemset.nix")
      // prev.lib.importJSON ./dawarich/gemset-overrides.json;
  };
}
