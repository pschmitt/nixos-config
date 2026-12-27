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
  version = "0.11.1";

  src = fetchFromGitHub {
    owner = "picogeeks";
    repo = "blip";
    tag = "v${finalAttrs.version}";
    hash = "sha256-FWTW1iSo9Kv+q5AcFuOTalf2KgY1Q8XfV4/FvoIZIn0=";
  };

  cargoHash = "sha256-bEeCG9g9TYC2/ZVJHNvcCIakdgY6Pvu/KnmNPWUOKw0=";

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
