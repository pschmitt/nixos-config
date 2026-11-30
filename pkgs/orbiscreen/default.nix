{
  lib,
  stdenv,
  rustPlatform,
  fetchurl,
  pkg-config,
  cmake,
  makeWrapper,
  qt6,
  gst_all_1,
  libxkbcommon,
  wayland,
  wayland-protocols,
  libdrm,
  pipewire,
}:

let
  gstPlugins = with gst_all_1; [
    gst-plugins-base
    gst-plugins-good
    gst-plugins-bad
    gst-plugins-ugly
    gst-libav
  ];
in
rustPlatform.buildRustPackage rec {
  pname = "orbiscreen";
  version = "0.46.0";

  src = fetchurl {
    url = "https://codeload.github.com/shadow-x78/orbiscreen/tar.gz/refs/tags/v${version}";
    name = "orbiscreen-${version}.tar.gz";
    hash = "sha256-AQMeeznfyD6MvNQCtLgrLYxEHphiHLA/NzNwAPIZRig=";
  };
  cargoLock.lockFile = ./Cargo.lock;

  nativeBuildInputs = [
    pkg-config
    cmake
    makeWrapper
    qt6.wrapQtAppsHook
  ];
  buildInputs = [
    gst_all_1.gstreamer
    gst_all_1.gst-plugins-base
    libxkbcommon
    wayland
    wayland-protocols
    libdrm
    pipewire
    qt6.qtbase
    qt6.qtwayland
  ];

  postPatch = ''
    substituteInPlace gui/CMakeLists.txt \
      --replace-fail 'set(CMAKE_SKIP_RPATH ON)' 'set(CMAKE_SKIP_RPATH OFF)' \
      --replace-fail 'set(CMAKE_SKIP_INSTALL_RPATH ON)' 'set(CMAKE_SKIP_INSTALL_RPATH OFF)'
  '';

  configurePhase = ''
    runHook preConfigure
    runHook postConfigure
  '';

  buildPhase = ''
    runHook preBuild
    cargoBuildHook
    cmake -S gui -B build-gui -DCMAKE_BUILD_TYPE=Release
    cmake --build build-gui -j "$NIX_BUILD_CORES"
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 target/${stdenv.hostPlatform.rust.rustcTarget}/release/orbiscreen "$out/bin/orbiscreen"
    install -Dm755 build-gui/orbiscreen-gui "$out/bin/orbiscreen-gui"
    mkdir -p "$out/share/orbiscreen/client"
    cp -r clients/web/. "$out/share/orbiscreen/client/"
    install -Dm644 data/com.orbiscreen.host.desktop "$out/share/applications/com.orbiscreen.host.desktop"
    install -Dm644 data/com.orbiscreen.host.metainfo.xml "$out/share/metainfo/com.orbiscreen.host.metainfo.xml"
    install -Dm644 data/orbiscreen.svg "$out/share/icons/hicolor/scalable/apps/orbiscreen.svg"
    runHook postInstall
  '';

  dontWrapQtApps = true;
  postFixup = ''
    wrapQtApp "$out/bin/orbiscreen-gui"
    wrapProgram "$out/bin/orbiscreen" \
      --set ORBISCREEN_CLIENT_DIR "$out/share/orbiscreen/client" \
      --prefix GST_PLUGIN_SYSTEM_PATH_1_0 : "${lib.makeSearchPath "lib/gstreamer-1.0" gstPlugins}"
  '';

  doCheck = false;

  meta = {
    description = "Stream a virtual Linux display to an Android device or browser";
    homepage = "https://orbiscreen.com/";
    license = lib.licenses.gpl3Plus;
    mainProgram = "orbiscreen-gui";
    platforms = lib.platforms.linux;
  };
}
