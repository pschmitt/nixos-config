# The ScanSnap iX500 over Wi-Fi, one command per job:
#   scan-pdf     scan the feeder into one PDF (the only one that talks to
#                the scanner)
#   scan-copy    scan and print: the photocopier
#   scan-mail    scan and mail the PDF
#   scan-listen  the Scan button: one PDF per press (listener hosts only)
# lib.sh holds what they share; it is put in front of each script.
{
  lib,
  writeShellApplication,
  symlinkJoin,
  coreutils,
  cups,
  findutils,
  getent,
  openssh,
  gawk,
  img2pdf,
  iputils,
  msmtp,
  poppler-utils,
  ocrmypdf,
  python3Packages,
  scansnack,
  systemd,
  tesseract,
  writers,
  # Defaults, overridable through SCAN_{SCANNER,PRINTER,PASSWORD_FILE}.
  scanner ? "scanner.lan",
  printer ? "bro",
  passwordFile ? "/run/secrets/scan-copy/password",
  # The Scan-button listener (scan-listen) is for the one host that runs it:
  # the scanner serves a single connection.
  listener ? false,
  # SSH host that talks to the scanner: scans and mails run there and a PDF
  # comes back (empty: this host talks to the scanner).
  remote ? "",
  # Sender of scan-mail: an msmtp account, and an optional From address
  # (empty: the account's own).
  mailAccount ? "default",
  mailFrom ? "",
  # Tesseract languages for the PDF text layer.
  ocrLanguages ? [
    "eng"
    "deu"
    "fra"
  ],
}:
let
  # Blank-page detection is the scanner app's own (margins ignored, share of ink).
  scan-drop-blank =
    writers.writePython3Bin "scan-drop-blank"
      {
        # An application, made importable (with its Pillow) for the helper.
        libraries = [ (python3Packages.toPythonModule scansnack) ];
      }
      ''
        import sys

        from scansnap.core.images import is_blank

        for path in sys.argv[1:]:
            with open(path, "rb") as f:
                if not is_blank(f.read()):
                    print(path)
      '';

  # Mails a scanned PDF through msmtp: an HTML mail with a preview of the
  # first page, a plain-text part for clients without HTML.
  scan-send-mail = writers.writePython3Bin "scan-send-mail" { flakeIgnore = [ "E501" ]; } (
    builtins.replaceStrings [ "@pdftoppm@" ] [ "${poppler-utils}/bin/pdftoppm" ] (
      builtins.readFile ./scan-send-mail.py
    )
  );

  settings = ''
    : "''${SCAN_SCANNER:=${scanner}}"
    : "''${SCAN_PRINTER:=${printer}}"
    : "''${SCAN_PASSWORD_FILE:=${passwordFile}}"
    : "''${SCAN_MAIL_ACCOUNT:=${mailAccount}}"
    : "''${SCAN_MAIL_FROM:=${mailFrom}}"
    : "''${SCAN_WAIT:=60}"
    : "''${SCAN_REMOTE=${remote}}"
    : "''${SCAN_OCR_LANGUAGES:=${lib.concatStringsSep "+" ocrLanguages}}"
  '';

  command =
    name: description: runtimeInputs:
    writeShellApplication {
      inherit name;
      runtimeInputs = [
        coreutils
        gawk
      ]
      ++ runtimeInputs;
      text = settings + builtins.readFile ./lib.sh + builtins.readFile ./${name}.sh;
      meta = {
        inherit description;
        platforms = lib.platforms.linux;
        license = lib.licenses.gpl3Only;
        maintainers = with lib.maintainers; [ pschmitt ];
      };
    };

  # What talks to the scanner and makes the PDF.
  scanInputs = [
    findutils
    getent
    img2pdf
    iputils
    ocrmypdf
    scan-drop-blank
    scansnack
    # OCRmyPDF's --rotate-pages needs the separate orientation model.
    (tesseract.override { enableLanguages = ocrLanguages ++ [ "osd" ]; })
  ];

  scan-pdf = command "scan-pdf" "Scan the ScanSnap iX500 feeder into one PDF" (
    scanInputs
    ++ [
      openssh
      systemd
    ]
  );
  scan-copy = command "scan-copy" "Photocopier: scan the ScanSnap iX500 feeder and print the pages" [
    cups
    poppler-utils
    scan-pdf
  ];
  scan-mail = command "scan-mail" "Scan the ScanSnap iX500 feeder and mail the PDF" [
    msmtp
    openssh
    poppler-utils
    scan-pdf
    scan-send-mail
  ];
  scan-listen = command "scan-listen" "ScanSnap iX500 Scan button: one PDF per press" scanInputs;
in
symlinkJoin {
  name = "scan-tools";
  paths = [
    scan-pdf
    scan-copy
    scan-mail
  ]
  ++ lib.optional listener scan-listen;
  meta = {
    description = "ScanSnap iX500 over Wi-Fi: scan-pdf, scan-copy, scan-mail, scan-listen";
    platforms = lib.platforms.linux;
    mainProgram = "scan-copy";
    license = lib.licenses.gpl3Only;
    maintainers = with lib.maintainers; [ pschmitt ];
  };
}
