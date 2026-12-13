# Photocopier: scan the sheets in the ScanSnap iX500 feeder over Wi-Fi, then
# print them on a CUPS queue. `scan-pdf` (the same script) writes a PDF instead.
{
  lib,
  writeShellApplication,
  symlinkJoin,
  coreutils,
  cups,
  findutils,
  getent,
  gawk,
  img2pdf,
  ocrmypdf,
  scansnack,
  tesseract,
  writers,
  # Defaults, overridable through SCAN_COPY_{SCANNER,PRINTER,PASSWORD_FILE}.
  scanner ? "scanner.lan",
  printer ? "bro",
  passwordFile ? "/run/secrets/scan-copy/password",
  # Tesseract languages for the PDF text layer.
  ocrLanguages ? [
    "eng"
    "deu"
    "fra"
  ],
}:
let
  # Blank-page detection is the scanner app's own (margins ignored, share of ink).
  scan-drop-blank = writers.writePython3Bin "scan-drop-blank" { libraries = [ scansnack ]; } ''
    import sys

    from scansnap.core.images import is_blank

    for path in sys.argv[1:]:
        with open(path, "rb") as f:
            if not is_blank(f.read()):
                print(path)
  '';

  scan-copy = writeShellApplication {
    name = "scan-copy";
    runtimeInputs = [
      coreutils
      cups
      findutils
      getent
      gawk
      img2pdf
      ocrmypdf
      scan-drop-blank
      scansnack
      (tesseract.override { enableLanguages = ocrLanguages; })
    ];
    text = ''
      : "''${SCAN_COPY_SCANNER:=${scanner}}"
      : "''${SCAN_COPY_PRINTER:=${printer}}"
      : "''${SCAN_COPY_PASSWORD_FILE:=${passwordFile}}"
      : "''${SCAN_COPY_OCR_LANGUAGES:=${lib.concatStringsSep "+" ocrLanguages}}"
    ''
    + builtins.readFile ./scan-copy.sh;
    meta = {
      description = "Copy machine: scan the ScanSnap iX500 feeder over Wi-Fi and print the pages";
      platforms = lib.platforms.linux;
      mainProgram = "scan-copy";
      license = lib.licenses.gpl3Only;
      maintainers = with lib.maintainers; [ pschmitt ];
    };
  };
in
symlinkJoin {
  inherit (scan-copy) name meta;
  paths = [ scan-copy ];
  # The script writes a PDF when it is started under this name.
  postBuild = ''
    ln -s scan-copy "$out/bin/scan-pdf"
  '';
}
