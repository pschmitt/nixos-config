# The printer and the scanner from a phone: one page and a small JSON API
# over scan-tools (scan-mail, scan-copy), lp and LibreOffice.
# services/print-scan-web.nix runs it.
{
  lib,
  runCommand,
  writers,
}:
let
  server = writers.writePython3Bin "print-scan-web" {
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ./server.py);
in
runCommand "print-scan-web"
  {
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
    install -Dm644 ${./index.html} $out/share/print-scan-web/index.html
  ''
