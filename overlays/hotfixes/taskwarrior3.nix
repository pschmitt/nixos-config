{ final, prev }:
{
  # Its build runs `cargo install cxxbridge-cmd` offline, and the newer cargo in
  # nixpkgs refuses the vendored clap ("locked to 4.6.7", vendored 4.6.6). Local
  # fix, no nixpkgs issue found: build with the stable release's Rust. Remove
  # when the unmodified taskwarrior3 builds.
  # Last reviewed 2026-12-25 against nixpkgs cdaea047fcab9e534ffff5011e32872ec500665d.
  taskwarrior3 = prev.taskwarrior3.override { inherit (final.stable) cargo rustc; };
}
