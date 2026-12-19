# The printer and the scanner from a phone: one page and a small JSON API
# over scan-tools (scan-mail, scan-copy), lp and LibreOffice.
# services/print-scan-web.nix runs it.
{
  lib,
  librsvg,
  pdfjs,
  python3Packages,
  runCommand,
  writers,
}:
let
  server = writers.writePython3Bin "print-scan-web" {
    flakeIgnore = [ "E501" ];
    libraries = with python3Packages; [
      authlib
      requests
    ];
  } (builtins.readFile ./server.py);
in
runCommand "print-scan-web"
  {
    nativeBuildInputs = [ librsvg ];
    meta = {
      description = "Web page for printing, scanning to mail and copying";
      mainProgram = "print-scan-web";
      platforms = lib.platforms.linux;
      license = lib.licenses.gpl3Only;
      maintainers = with lib.maintainers; [ pschmitt ];
    };
  }
  ''
    install -Dm755 ${lib.getExe server} $out/bin/print-scan-web
    share=$out/share/print-scan-web
    install -Dm644 ${./index.html} $share/index.html
    # Installable as an app (PWA): manifest and icons.
    install -Dm644 ${./manifest.webmanifest} $share/manifest.webmanifest
    install -Dm644 ${./icon.svg} $share/icon.svg
    ln -s ${pdfjs}/share/pdf.js $share/pdfjs
    rsvg-convert -w 192 -h 192 ${./icon.svg} -o $share/icon-192.png
    rsvg-convert -w 512 -h 512 ${./icon.svg} -o $share/icon-512.png
  ''
