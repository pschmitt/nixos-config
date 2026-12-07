{
  # services.orca.enable is still true on the laptops (checked 2026-12-07),
  # so orca's user unit would autostart without this. Introduced 2025-11-17:
  # https://github.com/NixOS/nixpkgs/pull/461953
  # ref: https://github.com/YaLTeR/niri/issues/2830
  systemd.user.services.orca.enable = false;
}
