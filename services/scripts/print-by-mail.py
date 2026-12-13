# Print the attachments of mail sent to the print address.
#
# Every run handles the mail to that address in the inbox: a sender on the
# allowlist whose mail passed the mail server's DMARC check gets its PDF and
# image attachments printed and a reply saying what was printed. Mail from
# anyone else is set aside without a reply (no backscatter, and nothing to
# tell a spammer that the address is live).
import argparse
import email
import html
import imaplib
import os
import re
import subprocess
import sys
import tempfile
from email import policy
from email.message import EmailMessage
from email.utils import parseaddr

PRINTABLE = {"application/pdf": "pdf", "image/jpeg": "jpg", "image/png": "png"}
BY_EXTENSION = {".pdf": "application/pdf", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".png": "image/png"}
MAX_ATTACHMENTS = 20
MAX_SIZE = 25 * 1024 * 1024


def log(text):
    print(text, file=sys.stderr, flush=True)


def authenticated(msg, sender, authserv_id, local_domains=()):
    """DMARC passed for the From domain, says our own mail server.

    Only the first Authentication-Results header of our server counts: it
    adds its own on top, so one a sender forged sits below it. Mail our
    server got from one of its own accounts (submission, after login) has
    none: for our own domains that is the good case, as mail from outside
    claiming such a sender always gets one (and fails DMARC).
    """
    domain = sender.rsplit("@", 1)[-1]
    ours = [
        h for h in (msg.get_all("Authentication-Results") or [])
        if " ".join(str(h).split()).split(";", 1)[0].strip().split(" ")[0].lower() == authserv_id.lower()
    ]
    if not ours:
        return domain in local_domains
    for header in ours:
        header = " ".join(str(header).split())
        match = re.search(r"\bdmarc=(\w+)", header)
        if not match or match.group(1).lower() != "pass":
            return False
        frm = re.search(r"\bdmarc=pass\b[^;]*?\bheader\.from=([^\s;]+)", header, re.IGNORECASE)
        return frm is None or frm.group(1).lower() == domain
    return False


def attachments(msg):
    """(name, type, data) of the printable attachments, then the others."""
    printable, skipped = [], []
    for part in msg.walk():
        if part.is_multipart():
            continue
        name = part.get_filename() or ""
        disposition = part.get_content_disposition()
        ctype = part.get_content_type()
        if ctype == "application/octet-stream":
            ctype = BY_EXTENSION.get(os.path.splitext(name.lower())[1], ctype)
        if ctype in PRINTABLE:
            # Inline pictures are logos and signatures, not documents.
            if ctype.startswith("image/") and disposition != "attachment":
                continue
            data = part.get_payload(decode=True) or b""
            printable.append((name or "attachment." + PRINTABLE[ctype], ctype, data))
        elif disposition == "attachment":
            skipped.append((name or "(unnamed)", ctype))
    return printable, skipped


def print_file(printer, title, path, image):
    cmd = ["lp", "-d", printer, "-t", title[:120]]
    if image:
        cmd += ["-o", "fit-to-page", "-o", "media=A4"]
    result = subprocess.run(cmd + ["--", path], capture_output=True, text=True)
    if result.returncode != 0:
        return None, (result.stderr.strip() or "lp failed")
    job = re.search(r"request id is (\S+)", result.stdout)
    return (job.group(1) if job else "queued"), None


def reply(args, msg, sender, results):
    printed = [r for r in results if r[0] == "ok"]
    out = EmailMessage()
    out["From"] = f"Printer <{args.address}>"
    out["To"] = sender
    # The original subject behind "Re:": mail clients (Gmail above all) only
    # thread a reply whose subject matches; the outcome is in the body.
    subject = " ".join(str(msg["Subject"] or "").split())
    out["Subject"] = subject if subject.lower().startswith("re:") else ("Re: " + subject).strip()
    out["Auto-Submitted"] = "auto-replied"
    if msg["Message-ID"]:
        out["In-Reply-To"] = msg["Message-ID"]
        out["References"] = (str(msg["References"] or "") + " " + str(msg["Message-ID"])).strip()

    icons = {"ok": "✅", "error": "❌", "skipped": "⏭️"}
    if results:
        lines = [f"{icons[kind]} {name}: {detail}" for kind, name, detail in results]
    else:
        lines = ["❌ No attachment to print: attach a PDF, JPEG or PNG."]
    head = f"Sent {len(printed)} file(s) to the printer ({args.printer})." if printed else "Nothing was printed."
    out.set_content(head + "\n\n" + "\n".join(lines) + "\n\n-- \nprint-by-mail\n")

    rows = "".join(
        f'<li style="margin:4px 0">{html.escape(line)}</li>' for line in lines
    )
    out.add_alternative(
        '<!DOCTYPE html><html><body style="margin:0;padding:24px;background:#f3f4f6;'
        'font-family:-apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;font-size:14px">'
        '<div style="max-width:520px;margin:0 auto;background:#ffffff;border-radius:12px;'
        'padding:24px 28px;box-shadow:0 1px 3px rgba(0,0,0,.08)">'
        f'<div style="font-size:22px;font-weight:600;color:#111827">🖨️ {html.escape(head)}</div>'
        f'<ul style="padding-left:18px;color:#111827">{rows}</ul>'
        '<div style="color:#6b7280">Two-sided, A4. The printer switches itself on; '
        "the first page takes about a minute when it was off.</div>"
        "</div></body></html>",
        subtype="html",
    )
    subprocess.run(["msmtp", "-a", args.account, "-t"], input=out.as_bytes(), check=True)


def handle(args, allowed, msg):
    """Print a mail's attachments; the folder to move the mail to."""
    sender = parseaddr(str(msg["From"] or ""))[1].lower()
    subject = str(msg["Subject"] or "")
    own = {a.lower() for a in [args.address, args.user, *args.alias]}
    auto = str(msg["Auto-Submitted"] or "no").lower()
    if sender in own or auto != "no":
        log(f"ignoring automatic mail from {sender or '(none)'}")
        return args.rejected_folder
    if sender not in allowed:
        log(f"rejected: {sender} is not allowed to print")
        return args.rejected_folder
    if not authenticated(msg, sender, args.authserv_id, args.local_domain):
        log(f"rejected: mail from {sender} did not pass DMARC")
        return args.rejected_folder

    printable, skipped = attachments(msg)
    results = []
    with tempfile.TemporaryDirectory() as tmp:
        for index, (name, ctype, data) in enumerate(printable):
            if index >= MAX_ATTACHMENTS:
                results.append(("skipped", name, f"more than {MAX_ATTACHMENTS} attachments"))
                continue
            if len(data) > MAX_SIZE:
                results.append(("skipped", name, "larger than 25 MB"))
                continue
            path = os.path.join(tmp, f"{index}.{PRINTABLE[ctype]}")
            with open(path, "wb") as f:
                f.write(data)
            title = f"{subject} - {name}" if subject else name
            job, error = print_file(args.printer, title, path, ctype.startswith("image/"))
            if error:
                results.append(("error", name, error))
            else:
                results.append(("ok", name, f"printing (job {job})"))
    for name, ctype in skipped:
        results.append(("skipped", name, f"{ctype} is not printed (only PDF, JPEG, PNG)"))

    log(f"{sender}: " + (", ".join(f"{n} {k}" for k, n, _ in results) or "no attachment"))
    reply(args, msg, sender, results)
    return args.done_folder


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--host", required=True)
    ap.add_argument("--user", required=True)
    ap.add_argument("--password-file", required=True)
    ap.add_argument("--account", default="default", help="msmtp account for replies")
    ap.add_argument("--address", required=True, help="the print address")
    ap.add_argument("--alias", action="append", default=[], help="another address that prints the same way")
    ap.add_argument("--allowed-file", required=True, help="allowed senders, one per line")
    ap.add_argument("--authserv-id", required=True, help="our mail server in Authentication-Results")
    ap.add_argument("--local-domain", action="append", default=[], help="our own mail domain: its accounts submit without DMARC")
    ap.add_argument("--printer", default="bro")
    ap.add_argument("--done-folder", default="Printed")
    ap.add_argument("--rejected-folder", default="Print rejected")
    args = ap.parse_args()

    with open(args.allowed_file) as f:
        allowed = {line.strip().lower() for line in f if line.strip() and not line.startswith("#")}
    with open(args.password_file) as f:
        password = f.read().strip()

    imap = imaplib.IMAP4_SSL(args.host)
    imap.login(args.user, password)
    for folder in (args.done_folder, args.rejected_folder):
        imap.create(f'"{folder}"')
    imap.select("INBOX")
    uids = []
    for addr in [args.address, *args.alias]:
        typ, data = imap.uid("SEARCH", None, "UNDELETED", "OR", "TO", addr, "OR", "CC", addr, "HEADER", "Delivered-To", addr)
        for uid in data[0].split() if typ == "OK" and data and data[0] else []:
            if uid not in uids:
                uids.append(uid)
    failed = 0
    for uid in uids:
        typ, fetched = imap.uid("FETCH", uid, "(BODY.PEEK[])")
        raw = next((item[1] for item in fetched if isinstance(item, tuple)), None)
        if typ != "OK" or raw is None:
            continue
        msg = email.message_from_bytes(raw, policy=policy.default)
        try:
            folder = handle(args, allowed, msg)
        except Exception as e:  # leave it in the inbox for the next run
            log(f"failed on message {uid.decode()}: {e}")
            failed += 1
            continue
        typ, _ = imap.uid("MOVE", uid, f'"{folder}"')
        if typ != "OK":
            imap.uid("COPY", uid, f'"{folder}"')
            imap.uid("STORE", uid, "+FLAGS", r"(\Deleted)")
            imap.expunge()
    imap.logout()
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
