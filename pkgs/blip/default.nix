{
  lib,
  rustPlatform,
  fetchFromGitHub,
  installShellFiles,
  nix-update-script,
  pkg-config,
  sqlite,
  writableTmpDirAsHomeHook,
}:

rustPlatform.buildRustPackage (finalAttrs: {
  pname = "blip";
  version = "0.11.0";

  src = fetchFromGitHub {
    owner = "picogeeks";
    repo = "blip";
    tag = "v${finalAttrs.version}";
    hash = "sha256-OloYfaznd8GSJujHyqKePTlU+Cb5Vai7zQYNqVoOHSY=";
  };

  cargoHash = "sha256-0XeN/jKbKTzOw4RymFMMZi3kSqZcCQqyNKXrpklczzc=";

  # The update notice suggests upstream's curl | bash installer.
  # BLIP_UPDATE_FAKE_LATEST and --check-update keep working.
  postPatch = ''
    substituteInPlace src/update.rs \
      --replace-fail 'detect_install_channel() != "source"' 'false'
  '';

  nativeBuildInputs = [
    installShellFiles
    pkg-config
  ];
  # Nixpkgs links rusqlite against system SQLite even with the bundled feature.
  buildInputs = [ sqlite ];
  # The tests install a desktop entry into $HOME.
  nativeCheckInputs = [ writableTmpDirAsHomeHook ];

  postInstall = ''
    installManPage man/blip.1
  '';

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Internet speed test TUI and command";
    homepage = "https://github.com/picogeeks/blip";
    license = lib.licenses.mit;
    maintainers = [ lib.maintainers.pschmitt ];
    mainProgram = "blip";
    platforms = lib.platforms.unix;
  };
})
