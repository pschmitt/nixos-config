{
  lib,
  appimageTools,
  fetchurl,
  makeWrapper,
}:

let
  pname = "orbiscreen-gui";
  version = "0.46.0";
  src = fetchurl {
    url = "https://github.com/shadow-x78/orbiscreen/releases/download/v${version}/orbiscreen-x86_64.AppImage";
    hash = "sha256-7aVaS+wAuzs687YTGGvqrTUiL2YPOUKEm36vM9Qevkk=";
  };
  contents = appimageTools.extract { inherit pname version src; };
in
appimageTools.wrapType2 {
  inherit pname version src;
  nativeBuildInputs = [ makeWrapper ];
  extraPkgs = pkgs: [
    pkgs.libselinux
    pkgs.libpng
    pkgs.libjpeg
    pkgs.libtiff
    pkgs.libwebp
    pkgs.zstd
  ];
  extraInstallCommands = ''
    makeWrapper "$out/bin/orbiscreen-gui" "$out/bin/orbiscreen" --set ORBISCREEN_CLI 1
    install -Dm644 ${contents}/com.orbiscreen.host.desktop "$out/share/applications/com.orbiscreen.host.desktop"
    cp -r ${contents}/usr/share/icons "$out/share/"
  '';
  meta = {
    description = "Stream a virtual Linux display to an Android device or browser";
    homepage = "https://orbiscreen.com/";
    license = lib.licenses.gpl3Plus;
    mainProgram = "orbiscreen-gui";
    platforms = [ "x86_64-linux" ];
  };
}
