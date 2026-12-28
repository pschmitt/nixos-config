{
  inputs,
  pkgs,
  ...
}:
{
  home.packages = [
    (inputs.fenix.packages.${pkgs.stdenv.hostPlatform.system}.complete.withComponents [
      "cargo"
      "clippy"
      "rust-analyzer"
      "rust-src"
      "rustc"
      "rustfmt"
    ])
  ];
}
