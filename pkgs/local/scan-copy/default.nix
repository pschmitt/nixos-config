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
  openssh,
  gawk,
  img2pdf,
  iputils,
  msmtp,
  ocrmypdf,
  python3Packages,
  scansnack,
  systemd,
  tesseract,
  writers,
  # Defaults, overridable through SCAN_COPY_{SCANNER,PRINTER,PASSWORD_FILE}.
  scanner ? "scanner.lan",
  printer ? "bro",
  passwordFile ? "/run/secrets/scan-copy/password",
  # The Scan-button listener (scan-listen, --listen) is for the one host that
  # runs it: the scanner serves a single connection.
  listener ? false,
  # SSH host that talks to the scanner: scans run there and a PDF comes back
  # (empty: this host talks to the scanner).
  remote ? "",
  # Sender of scans mailed with -m: an msmtp account, and an optional From
  # address (empty: the account's own).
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

  # Mails a scanned PDF through msmtp.
  scan-send-mail = writers.writePython3Bin "scan-send-mail" { flakeIgnore = [ "E501" ]; } ''
    import argparse
    import datetime
    import subprocess
    from email.message import EmailMessage

    ap = argparse.ArgumentParser()
    ap.add_argument("--to", required=True)
    ap.add_argument("--from", dest="sender", default="")
    ap.add_argument("--account", default="default")
    ap.add_argument("--pages", default="")
    ap.add_argument("pdf")
    args = ap.parse_args()

    msg = EmailMessage()
    msg["To"] = args.to
    if args.sender:
        msg["From"] = args.sender
    msg["Subject"] = "Scan " + datetime.datetime.now().strftime("%Y-%m-%d %H:%M")
    pages = f" ({args.pages} page(s))" if args.pages else ""
    msg.set_content("Scanned document attached" + pages + ".")
    with open(args.pdf, "rb") as f:
        msg.add_attachment(
            f.read(),
            maintype="application",
            subtype="pdf",
            filename=args.pdf.rsplit("/", 1)[-1],
        )
    subprocess.run(["msmtp", "-a", args.account, "-t"], input=msg.as_bytes(), check=True)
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
      iputils
      msmtp
      ocrmypdf
      openssh
      scan-drop-blank
      scan-send-mail
      scansnack
      systemd
      (tesseract.override { enableLanguages = ocrLanguages; })
    ];
    text = ''
      : "''${SCAN_COPY_SCANNER:=${scanner}}"
      : "''${SCAN_COPY_PRINTER:=${printer}}"
      : "''${SCAN_COPY_PASSWORD_FILE:=${passwordFile}}"
      : "''${SCAN_COPY_MAIL_ACCOUNT:=${mailAccount}}"
      : "''${SCAN_COPY_MAIL_FROM:=${mailFrom}}"
      : "''${SCAN_COPY_WAIT:=60}"
      : "''${SCAN_COPY_REMOTE=${remote}}"
      : "''${SCAN_COPY_LISTENER:=${if listener then "1" else "0"}}"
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
  # The script writes a PDF (scan-pdf) or waits for the Scan button
  # (scan-listen) when it is started under these names.
  postBuild = ''
    ln -s scan-copy "$out/bin/scan-pdf"
    ${lib.optionalString listener ''ln -s scan-copy "$out/bin/scan-listen"''}
  '';
}
