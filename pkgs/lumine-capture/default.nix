{
  fetchFromGitHub,
  autoPatchelfHook,
  lib,
  onnxruntime,
  oniguruma,
  pkg-config,
  pipewire,
  rustPlatform,
  wayland,
  libxkbcommon,
  openssl,
  zlib,
}:

let
  source = fetchFromGitHub {
    owner = "Netflate";
    repo = "LumineCapture";
    rev = "v0.5.1";
    hash = "sha256-dYIvuK1jFNatgbvvFQP/p5tNCRSuRQKu+34NEoylvcU=";
  };
in
rustPlatform.buildRustPackage {
  pname = "lumine-capture";
  version = "0.5.1";

  src = source;

  # Upstream lock with an updated root certificate bundle.
  cargoLock.lockFile = ./Cargo.lock;
  postPatch = ''
    cp ${./Cargo.lock} Cargo.lock
  '';

  nativeBuildInputs = [
    autoPatchelfHook
    pkg-config
    rustPlatform.bindgenHook
  ];

  ORT_LIB_LOCATION = "${onnxruntime}/lib";
  ORT_PREFER_DYNAMIC_LINK = "1";

  buildInputs = [
    libxkbcommon
    openssl
    onnxruntime
    oniguruma
    pipewire
    wayland
    zlib
  ];

  checkFlags = [
    # Counts real processes, and sees a stopped one that is not reaped yet on
    # a busy builder
    "--skip=ocr::daemon::tests::real_daemon_processes_do_not_stack"
  ];

  postInstall = ''
    install -Dm644 assets/lumine-capture.desktop $out/share/applications/lumine-capture.desktop
    for icon in assets/hicolor/*/apps/*; do
      install -Dm644 "$icon" "$out/share/icons/hicolor/''${icon#assets/hicolor/}"
    done
  '';

  meta = {
    description = "Screenshot and annotation tool for Wayland with built-in OCR";
    homepage = "https://github.com/Netflate/LumineCapture";
    license = [
      lib.licenses.mit
      lib.licenses.asl20
    ];
    mainProgram = "lumine-capture";
    platforms = lib.platforms.linux;
  };
}
