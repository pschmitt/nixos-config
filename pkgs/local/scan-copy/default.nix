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
  poppler-utils,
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

  # Mails a scanned PDF through msmtp: an HTML mail with a preview of the
  # first page, a plain-text part for clients without HTML.
  scan-send-mail = writers.writePython3Bin "scan-send-mail" { flakeIgnore = [ "E501" ]; } ''
    import argparse
    import datetime
    import html
    import os
    import socket
    import subprocess
    import tempfile
    from email.message import EmailMessage
    from email.utils import make_msgid

    ap = argparse.ArgumentParser()
    ap.add_argument("--to", required=True)
    ap.add_argument("--from", dest="sender", default="")
    ap.add_argument("--account", default="default")
    ap.add_argument("--pages", default="")
    ap.add_argument("--ocr", action="store_true", help="the PDF has a text layer")
    ap.add_argument("pdf")
    args = ap.parse_args()

    now = datetime.datetime.now()
    name = os.path.basename(args.pdf)
    size = os.path.getsize(args.pdf)
    size_h = f"{size / 1048576:.1f} MB" if size >= 1048576 else f"{max(1, size // 1024)} KB"
    pages_h = ""
    if args.pages.isdigit():
        n = int(args.pages)
        pages_h = f"{n} page" + ("" if n == 1 else "s")
    when = now.strftime("%a %d %b %Y, %H:%M")
    host = socket.gethostname()
    kind = "Searchable PDF (text recognised)" if args.ocr else "PDF"

    facts = [("📄 File", name), ("📑 Pages", pages_h), ("💾 Size", size_h),
             ("🕒 Scanned", f"{when} on {host}"), ("🔎 Format", kind)]
    facts = [(k, v) for k, v in facts if v]

    msg = EmailMessage()
    msg["To"] = args.to
    if args.sender:
        msg["From"] = args.sender
    subject = "📠 Scan from " + now.strftime("%d %b %Y, %H:%M")
    if pages_h:
        subject += f" · {pages_h}"
    msg["Subject"] = subject

    width = max(len(k) for k, _ in facts)
    lines = "".join(f"  {k.ljust(width)}  {v}\n" for k, v in facts)
    msg.set_content(f"📠 Here is your scan.\n\n{lines}\n⬇️ The PDF is attached to this mail.\n\n-- \nscan-copy\n")

    # A preview of the first page; the mail goes out without one if that fails.
    preview = None
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, "preview")
        r = subprocess.run(
            ["${poppler-utils}/bin/pdftoppm", "-png", "-singlefile", "-f", "1", "-l", "1", "-scale-to", "480", args.pdf, out],
            capture_output=True,
        )
        if r.returncode == 0 and os.path.exists(out + ".png"):
            with open(out + ".png", "rb") as f:
                preview = f.read()

    cid = make_msgid(domain="scan-copy.invalid")
    rows = "".join(
        '<tr><td style="padding:6px 16px 6px 0;color:#6b7280;white-space:nowrap">'
        f"{html.escape(k)}</td>"
        f'<td style="padding:6px 0;color:#111827">{html.escape(v)}</td></tr>'
        for k, v in facts
    )
    img = ""
    if preview:
        img = (
            '<div style="margin:20px 0 4px;text-align:center">'
            f'<img src="cid:{cid[1:-1]}" alt="First page" width="240" '
            'style="max-width:100%;border:1px solid #e5e7eb;border-radius:6px;'
            'box-shadow:0 2px 8px rgba(0,0,0,.08)"></div>'
            '<div style="text-align:center;color:#9ca3af;font-size:12px">'
            "Preview of the first page (only a picture)</div>"
        )
    # The preview cannot open the PDF (mail clients do not link to
    # attachments): point at the attachment instead.
    arrow = (
        '<div style="margin:22px 0 0;padding:16px 18px;background:#fef3c7;'
        'border:2px solid #f59e0b;border-radius:10px;text-align:center">'
        '<div style="font-size:17px;font-weight:700;color:#92400e">'
        "The full PDF is attached to this mail</div>"
        '<div style="margin-top:4px;color:#92400e">'
        "Open it from the attachment below</div>"
        '<div style="font-size:44px;line-height:1.1;margin-top:8px;color:#d97706">'
        "&#11015;&#xFE0E;</div>"
        "</div>"
    )
    body = (
        '<!DOCTYPE html><html><body style="margin:0;padding:24px;background:#f3f4f6;'
        'font-family:-apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;font-size:14px">'
        '<div style="max-width:520px;margin:0 auto;background:#ffffff;border-radius:12px;'
        'padding:24px 28px;box-shadow:0 1px 3px rgba(0,0,0,.08)">'
        '<div style="font-size:22px;font-weight:600;color:#111827">📠 Your scan is here</div>'
        '<div style="margin:6px 0 18px;color:#6b7280">&#11015;&#xFE0F; The PDF is attached at the bottom of this mail.</div>'
        f'<table style="border-collapse:collapse">{rows}</table>'
        f"{img}{arrow}"
        "</div>"
        '<div style="text-align:center;color:#9ca3af;font-size:12px;margin-top:14px">'
        "sent by scan-copy</div>"
        "</body></html>"
    )
    msg.add_alternative(body, subtype="html")
    if preview:
        msg.get_payload()[1].add_related(preview, maintype="image", subtype="png", cid=cid)

    with open(args.pdf, "rb") as f:
        msg.add_attachment(f.read(), maintype="application", subtype="pdf", filename=name)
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
