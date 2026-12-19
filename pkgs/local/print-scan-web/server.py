# print-scan-web: the printer and the scanner from a phone. One page
# (index.html) and a small JSON API over the tools that do the work:
#
#   scan-pdf            scan the feeder into a PDF to download
#   scan-mail ADDRESS   scan the feeder and mail the PDF
#   scan-copy -n N      scan the feeder and print it: the copier
#   lp                  print an uploaded PDF or image
#   soffice             turn an uploaded document (Word, LibreOffice, text)
#                       into a PDF first
#   cancel              cancel a print job
#
# Printer and scanner share one Home Assistant power socket: a scan switches
# it on first, and the page has a switch for it. What happens is logged for
# the page's console (GET /api/log).
#
# GET /api describes the REST API (the page uses the same).
#
# It binds to localhost behind nginx, which lets in the LAN and the VPNs
# only. One scan runs at a time: the scanner serves a single connection.
import argparse
import base64
import collections
import shutil
import json
import mimetypes
import os
import signal
import re
import secrets
import subprocess
import tempfile
import threading
import time
import urllib.request
import uuid
from email import policy
from email.parser import BytesParser
from http import HTTPStatus
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, quote, urlsplit

import requests
from authlib.integrations.requests_client import OAuth2Session
from authlib.jose import JsonWebToken
from authlib.oidc.core import CodeIDToken

MAX_BODY = 60 * 1024 * 1024
MAX_FILE = 25 * 1024 * 1024
MAX_FILES = 10
MAX_COPIES = 20
EMAIL = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._%+-]*@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$")
MAGIC = [(b"%PDF", "pdf"), (b"\xff\xd8\xff", "jpg"), (b"\x89PNG\r\n\x1a\n", "png")]
# Documents LibreOffice turns into PDFs, by extension.
DOCUMENTS = {
    ".doc", ".docx", ".odt", ".rtf", ".txt", ".md",
    ".xls", ".xlsx", ".ods", ".csv",
    ".ppt", ".pptx", ".odp",
}
CONVERT_TIMEOUT = 180
JOB_TIMEOUT = 15 * 60
KEEP_JOBS = 20
KEEP_PDF = 60 * 60
KEEP_LOG = 300
POWER_ON_WAIT = 90

API_HELP = """print-scan-web REST API

Scans (one at a time; 409 while the scanner is busy). JSON body, all optional
but "to" and "copies":
  color: false     grayscale instead of color
  simplex: true    front sides only
  dpi: 150|200|300|600   resolution (default 300)
  keep: false      don't also file the PDF in the inbox on the server
They answer 202 with a job; add ?wait=1 to get the finished job instead (and
the PDF itself for scan/pdf).

  POST /api/scan/pdf               scan into a PDF; download it from the job
  POST /api/scan/mail {"to": ADDRESS}
  POST /api/scan/copy {"copies": 1-20, "onesided": false}
  GET  /api/jobs/ID                state: running, done or failed (+ stage, error)
  GET  /api/jobs/ID/pdf            the PDF of a finished scan/pdf job (kept 1 h)
  POST /api/jobs/ID/cancel         stop a running scan

Printing: multipart/form-data, fields file (repeat, up to 10: PDF, JPEG, PNG,
Office and LibreOffice documents, text), copies (1-20), onesided (1).
  POST /api/print
  GET  /api/inbox?limit=20          newest PDFs filed on the server (needs the
                                    Kanidm login, office-users; 401 without)
  GET  /api/inbox/file?name=X       one of them
  GET  /api/inbox/thumb?name=X      {"thumb", "pages"} of one of them
  POST /api/thumb                  a PDF (raw body) -> {"thumb": data URL of page 1}
  POST /api/print/cancel {"id": N} cancel a job in the printer queue

Power (printer and scanner share one socket; scans switch it on themselves):
  POST /api/power {"on": true}     switch it on or off (off: 409 while busy)

  GET  /api/status                 scanner, printer, queue, power, recent jobs
  GET  /api/log?after=N            what happened, entries after number N

Examples:
  curl -X POST 'https://HOST/api/scan/pdf?wait=1' -o scan.pdf
  curl -X POST -d '{"to": "me@example.com", "color": true}' https://HOST/api/scan/mail
  curl -F file=@letter.docx -F copies=2 https://HOST/api/print
"""

# What the scan tools say on stderr (NO_COLOR), in German for the page.
STAGES = [
    (re.compile(r"Waiting for the scanner"), "Warte auf den Scanner – bitte einschalten und Deckel öffnen …"),
    (re.compile(r"No answer from"), "Scanner antwortet nicht, versuche es trotzdem …"),
    (re.compile(r"Pausing scan-listen"), "Scanner wird vorbereitet …"),
    (re.compile(r"Scanning on"), "Scanne …"),
    (re.compile(r"Scanned (\d+) page"), "{0} Seite(n) gescannt"),
    (re.compile(r"Dropped (\d+) blank"), "{0} leere Seite(n) entfernt"),
    (re.compile(r"Running OCR"), "Texterkennung läuft …"),
    (re.compile(r"Printing"), "Wird gedruckt …"),
    (re.compile(r"Sent to"), "An den Drucker geschickt"),
    (re.compile(r"Mailed"), "Mail ist unterwegs"),
]
ERRORS = [
    (re.compile(r"nothing was scanned"), "Nichts gescannt – liegt Papier im Einzug?"),
    (re.compile(r"every page was blank"), "Alle Seiten waren leer."),
    (re.compile(r"cannot resolve the scanner|Cannot talk to the scanner|Connection|timed out", re.I),
     "Der Scanner ist nicht erreichbar – ist er eingeschaltet und der Deckel offen?"),
]


class Log:
    """What happened, for the journal and the page's console."""

    def __init__(self):
        self.lock = threading.Lock()
        self.entries = collections.deque(maxlen=KEEP_LOG)
        self.seq = 0

    def add(self, text, level="info"):
        print(text, flush=True)
        with self.lock:
            self.seq += 1
            self.entries.append({"n": self.seq, "t": time.time(), "level": level, "msg": text})

    def after(self, n):
        with self.lock:
            return [e for e in self.entries if e["n"] > n], self.seq


LOG = Log()


def log(text, level="info"):
    LOG.add(text, level)


class Power:
    """The printer/scanner socket in Home Assistant (None: not configured)."""

    def __init__(self, url, token_file, switch):
        self.url, self.token_file, self.switch = url.rstrip("/"), token_file, switch
        self.lock = threading.Lock()
        self.value, self.at = "unknown", 0.0

    def enabled(self):
        return bool(self.url and self.token_file and self.switch)

    def call(self, method, path, payload=None):
        with open(self.token_file) as f:
            token = f.read().strip()
        req = urllib.request.Request(
            f"{self.url}/api/{path}", method=method,
            data=None if payload is None else json.dumps(payload).encode(),
            headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
        )
        with urllib.request.urlopen(req, timeout=10) as resp:
            return json.loads(resp.read() or b"null")

    def state(self):
        if not self.enabled():
            return None
        with self.lock:
            if time.time() - self.at > 5:
                try:
                    self.value = self.call("GET", f"states/{self.switch}").get("state", "unknown")
                except (OSError, ValueError) as e:
                    log(f"Home Assistant: Steckdose nicht abfragbar: {e}", "warn")
                    self.value = "unknown"
                self.at = time.time()
            return self.value

    def set(self, on):
        self.call("POST", f"services/switch/turn_{'on' if on else 'off'}", {"entity_id": self.switch})
        with self.lock:
            self.value, self.at = ("on" if on else "off"), time.time()

    def touch(self, state):
        """Restart Home Assistant's hour until it switches the socket off."""
        try:
            self.call("POST", "events/cups_printer_job", {"state": state, "printer": "scanner"})
        except (OSError, ValueError) as e:
            log(f"Home Assistant: Ereignis nicht gesendet: {e}", "warn")


POWER = Power("", "", "")


class Jobs:
    def __init__(self):
        self.lock = threading.Lock()
        self.scanner = threading.Lock()
        self.jobs = {}

    def new(self, kind, title):
        job = {
            "id": uuid.uuid4().hex[:12],
            "kind": kind,
            "title": title,
            "state": "running",
            "stage": "Startet …",
            "pages": None,
            "error": None,
            "started": time.time(),
            "finished": None,
            "download": None,
            "name": None,
            "thumb": None,
        }
        with self.lock:
            self.jobs[job["id"]] = job
            for old in sorted(self.jobs.values(), key=lambda j: j["started"])[:-KEEP_JOBS]:
                drop_pdf(old)
                del self.jobs[old["id"]]
        return job

    def update(self, job, **fields):
        with self.lock:
            job.update(fields)

    def get(self, job_id):
        with self.lock:
            job = self.jobs.get(job_id)
            return dict(job) if job else None

    def wait(self, job_id):
        while True:
            job = self.get(job_id)
            if job is None or job["state"] != "running":
                return job
            time.sleep(0.5)

    def recent(self, count=5):
        with self.lock:
            return [public(j) for j in sorted(self.jobs.values(), key=lambda j: -j["started"])[:count]]

    def expire(self):
        with self.lock:
            for job in self.jobs.values():
                if job.get("_pdf") and job["finished"] and time.time() - job["finished"] > KEEP_PDF:
                    drop_pdf(job)


def drop_pdf(job):
    if job.get("_dir"):
        shutil.rmtree(job["_dir"], ignore_errors=True)
    job["_pdf"] = job["_dir"] = job["download"] = None


def public(job):
    return {k: v for k, v in job.items() if not k.startswith("_")}


JOBS = Jobs()
STATUS = None


def power_up(job):
    """Switch the socket on if the scanner is off, and wait for it."""
    if not POWER.enabled():
        return
    POWER.touch("scan")
    if STATUS.reachable():
        return
    JOBS.update(job, stage="Scanner wird eingeschaltet …")
    try:
        if POWER.state() != "on":
            log(f"[{job['id']}] Steckdose wird eingeschaltet")
            POWER.set(True)
    except (OSError, ValueError) as e:
        log(f"[{job['id']}] Home Assistant: einschalten fehlgeschlagen: {e}", "error")
        return
    deadline = time.time() + POWER_ON_WAIT
    while time.time() < deadline and not job.get("_cancel"):
        if STATUS.reachable():
            log(f"[{job['id']}] Scanner ist da")
            # It answers pings before its scan service is up.
            time.sleep(5)
            return
        time.sleep(2)
    if not job.get("_cancel"):
        log(f"[{job['id']}] Scanner nach {POWER_ON_WAIT} s noch nicht erreichbar – Deckel offen?", "warn")


def run_scan(job, cmd):
    """Run a scan tool, following its progress; the scanner lock is held."""
    last = ""
    env = dict(os.environ, NO_COLOR="1")
    log(f"[{job['id']}] {job['title']}: {' '.join(cmd)}")
    try:
        power_up(job)
        if job.get("_cancel"):
            raise InterruptedError
        proc = subprocess.Popen(
            cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE, text=True, env=env, start_new_session=True,
        )
        JOBS.update(job, _proc=proc)
        timer = threading.Timer(JOB_TIMEOUT, proc.kill)
        timer.start()
        try:
            for line in proc.stderr:
                line = line.strip()
                if not line:
                    continue
                last = line
                log(f"[{job['id']}] {line}")
                for pattern, text in STAGES:
                    match = pattern.search(line)
                    if match:
                        fields = {"stage": text.format(*match.groups())}
                        if pattern.pattern.startswith("Scanned"):
                            fields["pages"] = int(match.group(1))
                        JOBS.update(job, **fields)
                        break
            code = proc.wait()
        finally:
            timer.cancel()
    except InterruptedError:
        code = -1
    except OSError as e:
        code, last = 127, str(e)
    finally:
        JOBS.scanner.release()
        if POWER.enabled():
            POWER.touch("scan")

    if job.get("_cancel"):
        if job.get("_dir"):
            drop_pdf(job)
        JOBS.update(job, state="canceled", finished=time.time(), error="Abgebrochen")
        log(f"[{job['id']}] abgebrochen", "warn")
        return
    if code == 0:
        fields = {"state": "done", "finished": time.time()}
        if job.get("_pdf"):
            fields["download"] = f"/api/jobs/{job['id']}/pdf"
            fields["name"] = pdf_name(job["_pdf"], job["started"])
            fields["thumb"] = thumbnail(job["_pdf"])
            if job.get("_keep"):
                fields["stored"] = keep_pdf(job["_pdf"], job["_keep"], fields["name"])
        elif job.get("_keep"):
            # scan-mail and scan-copy filed their own copy: find it.
            fields["stored"] = newest_since(job["_keep"], job["started"] - 2)
        JOBS.update(job, **fields)
        log(f"[{job['id']}] fertig" + (f", {job['pages']} Seite(n)" if job.get("pages") else ""))
        return
    if job.get("_dir"):
        drop_pdf(job)
    message = next((text for pattern, text in ERRORS if pattern.search(last)), None)
    JOBS.update(
        job, state="failed", finished=time.time(),
        error=message or f"Fehlgeschlagen: {last or f'exit {code}'}",
    )
    log(f"[{job['id']}] fehlgeschlagen: {message or last or code}", "error")


def thumbnail(pdf):
    """Page 1 as a small JPEG data URL, for the history on the page."""
    # pdftoppm cannot write to stdout (poppler 26), so via a temp dir.
    with tempfile.TemporaryDirectory(prefix="thumb-") as tmp:
        try:
            subprocess.run(["pdftoppm", "-jpeg", "-jpegopt", "quality=70", "-singlefile", "-f", "1", "-l", "1",
                            "-scale-to", "160", pdf, os.path.join(tmp, "t")], capture_output=True, timeout=30)
            with open(os.path.join(tmp, "t.jpg"), "rb") as f:
                out = f.read()
        except (OSError, subprocess.TimeoutExpired):
            return None
    return "data:image/jpeg;base64," + base64.b64encode(out).decode() if out else None


def pdf_name(pdf, started):
    """A file name for a scan: its date and the first line of text on it."""
    stamp = time.strftime("%Y-%m-%d %H-%M", time.localtime(started))
    snippet = ""
    try:
        text = subprocess.run(["pdftotext", "-l", "1", "-layout", pdf, "-"], capture_output=True, text=True, timeout=20).stdout
        for line in text.splitlines()[:40]:
            words = re.findall(r"[^\W\d_][\w.&-]*", line)
            # OCR reads logos and icons as short junk ("rå"): trim it.
            while words and len(words[0]) < 3:
                words.pop(0)
            while words and len(words[-1]) < 2:
                words.pop()
            if sum(len(w) for w in words) >= 6:
                snippet = " ".join(words)[:48].rstrip(" .-")
                break
    except (OSError, subprocess.TimeoutExpired):
        pass
    return f"Scan {stamp}" + (f" – {snippet}" if snippet else "")


def cancel_scan(job_id):
    """Stop a running scan: its tool gets SIGTERM (its traps resume scan-listen)."""
    with JOBS.lock:
        job = JOBS.jobs.get(job_id)
        if not job or job["state"] != "running":
            return False
        job["_cancel"] = True
        job["stage"] = "Wird abgebrochen …"
        proc = job.get("_proc")
    if proc and proc.poll() is None:
        try:
            os.killpg(proc.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
    return True


def cancel_print(printer, job_id):
    result = subprocess.run(["cancel", f"{printer}-{job_id}"], capture_output=True, text=True, timeout=10)
    if result.returncode == 0:
        log(f"Druckauftrag {job_id} abgebrochen")
        return None
    err = result.stderr.strip() or "cancel failed"
    log(f"Druckauftrag {job_id} nicht abgebrochen: {err}", "error")
    return "Darf ich nicht abbrechen (anderer Absender)" if "authorized" in err.lower() or "forbidden" in err.lower() else err


INBOX = ""

# Files next to index.html: what makes the page installable as an app.
ASSETS = {
    "/manifest.webmanifest": "application/manifest+json",
    "/icon.svg": "image/svg+xml",
    "/icon-192.png": "image/png",
    "/icon-512.png": "image/png",
}

SERVICE_WORKER = b"""self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (e) => e.waitUntil(self.clients.claim()));
self.addEventListener("notificationclick", (e) => {
  e.notification.close();
  e.waitUntil(self.clients.matchAll({ type: "window" }).then((ws) => ws.length ? ws[0].focus() : self.clients.openWindow("/")));
});
"""


class OfficeAuth:
    """OIDC login state and short-lived, opaque server-side sessions."""

    def __init__(self, issuer, hosts, group):
        self.issuer = issuer.rstrip("/")
        self.hosts = set(hosts)
        self.group = group
        self.lock = threading.Lock()
        self.flows = {}
        self.sessions = {}

    def metadata(self):
        response = requests.get(self.issuer + "/.well-known/openid-configuration", timeout=10)
        response.raise_for_status()
        metadata = response.json()
        if metadata.get("issuer") != self.issuer:
            raise ValueError("unexpected OIDC issuer")
        return metadata

    def client(self, redirect):
        return OAuth2Session("print-scan-web", scope="openid profile email groups_name",
                             redirect_uri=redirect, token_endpoint_auth_method="none",
                             code_challenge_method="S256")

    def login(self, host):
        if host not in self.hosts:
            raise ValueError("unknown host")
        redirect = "https://" + host + "/auth/oidc/callback"
        metadata = self.metadata()
        state, nonce, verifier = (secrets.token_urlsafe(32) for _ in range(3))
        url, _ = self.client(redirect).create_authorization_url(
            metadata["authorization_endpoint"], state=state, nonce=nonce, code_verifier=verifier)
        now = time.time()
        with self.lock:
            self.flows = {k: v for k, v in self.flows.items() if v[0] > now}
            if len(self.flows) >= 1000:
                raise ValueError("too many pending logins")
            self.flows[state] = (now + 600, nonce, verifier, redirect)
        return state, url

    def callback(self, host, state, cookie, code):
        if not state or not cookie or not secrets.compare_digest(state, cookie) or not code:
            raise ValueError("invalid login state")
        with self.lock:
            flow = self.flows.pop(state, None)
        if not flow or flow[0] < time.time() or flow[3] != "https://" + host + "/auth/oidc/callback":
            raise ValueError("expired login state")
        metadata = self.metadata()
        client = self.client(flow[3])
        token = client.fetch_token(metadata["token_endpoint"], code=code, code_verifier=flow[2], timeout=10)
        keys = requests.get(metadata["jwks_uri"], timeout=10)
        keys.raise_for_status()
        claims = JsonWebToken(["ES256", "RS256"]).decode(
            token["id_token"], keys.json(), claims_cls=CodeIDToken,
            claims_options={"iss": {"essential": True, "value": self.issuer},
                            "aud": {"essential": True, "value": "print-scan-web"}},
            claims_params={"nonce": flow[1], "client_id": "print-scan-web", "access_token": token["access_token"]})
        claims.validate()
        response = client.get(metadata["userinfo_endpoint"], timeout=10)
        response.raise_for_status()
        user = response.json()
        groups = user.get("groups")
        if user.get("sub") != claims.get("sub") or not isinstance(groups, list) or self.group not in groups:
            raise ValueError("not a member of the office group")
        name = user.get("preferred_username")
        if not isinstance(name, str) or not name:
            raise ValueError("missing username")
        session = secrets.token_urlsafe(32)
        now = time.time()
        with self.lock:
            self.sessions = {k: v for k, v in self.sessions.items() if v[0] > now}
            self.sessions[session] = (now + 8 * 3600, name)
        return session

    def user(self, session):
        with self.lock:
            entry = self.sessions.get(session)
            if not entry or entry[0] <= time.time():
                self.sessions.pop(session, None)
                return ""
            return entry[1]


def keep_pdf(pdf, inbox, name):
    """Also file a downloaded scan in the inbox on this host."""
    try:
        os.makedirs(inbox, exist_ok=True)
        base = os.path.join(inbox, name.replace("/", "-"))
        dest, n = base + ".pdf", 1
        while os.path.exists(dest):  # same minute, same letterhead
            n += 1
            dest = f"{base} ({n}).pdf"
        shutil.copyfile(pdf, dest)
        log(f"gespeichert: {dest}")
        return os.path.basename(dest)
    except OSError as e:
        log(f"nicht gespeichert in {inbox}: {e}", "warn")
    return None


def inbox_list(limit):
    """The newest PDFs in the inbox: scans from the page, the scanner's
    button and anything else filed there."""
    if not INBOX:
        return []
    try:
        entries = [e for e in os.scandir(INBOX) if e.name.lower().endswith(".pdf") and e.is_file()]
    except OSError:
        return []
    entries.sort(key=lambda e: e.stat().st_mtime, reverse=True)
    return [{"name": e.name, "mtime": e.stat().st_mtime, "size": e.stat().st_size} for e in entries[:limit]]


def newest_since(inbox, since):
    newest = next(iter(inbox_list(1)), None)
    return newest["name"] if newest and newest["mtime"] >= since else None


def inbox_path(name):
    """A PDF in the inbox by its plain file name, nothing outside it."""
    if not INBOX or not name or name != os.path.basename(name) or name.startswith(".") or not name.lower().endswith(".pdf"):
        return None
    path = os.path.join(INBOX, name)
    return path if os.path.isfile(path) else None


THUMBS = {}  # (name, mtime) -> {"thumb", "pages"}


def inbox_thumb(path):
    key = (os.path.basename(path), os.path.getmtime(path))
    if key not in THUMBS:
        pages = None
        try:
            out = subprocess.run(["pdfinfo", path], capture_output=True, text=True, timeout=20).stdout
            pages = int(next((line.split()[-1] for line in out.splitlines() if line.startswith("Pages:")), 0)) or None
        except (OSError, subprocess.SubprocessError, ValueError):
            pass
        if len(THUMBS) > 200:
            THUMBS.clear()
        THUMBS[key] = {"thumb": thumbnail(path), "pages": pages}
    return THUMBS[key]


def start_scan(kind, title, cmd, keep=False):
    if not JOBS.scanner.acquire(blocking=False):
        return None
    job = JOBS.new(kind, title)
    if kind == "pdf":
        workdir = tempfile.mkdtemp(prefix="scan-")
        pdf = os.path.join(workdir, time.strftime("scan-%Y-%m-%d_%H-%M-%S.pdf"))
        JOBS.update(job, _dir=workdir, _pdf=pdf, _keep=INBOX if keep else None)
        cmd = cmd + ["-o", pdf]
    elif keep and INBOX:
        # scan-mail and scan-copy file their own copy.
        cmd = cmd[:1] + ["-k", INBOX] + cmd[1:]
        JOBS.update(job, _keep=INBOX)
    threading.Thread(target=run_scan, args=(job, cmd), daemon=True).start()
    return job


DPIS = {150, 200, 300, 600}


def scan_flags(body):
    flags = []
    try:
        dpi = int(body.get("dpi", 300))
    except (TypeError, ValueError):
        dpi = 300
    if dpi in DPIS and dpi != 300:
        flags += ["-r", str(dpi)]
    if body.get("color", True):
        flags.append("-c")
    if body.get("simplex"):
        flags.append("-D")
    return flags


def copies_of(value):
    try:
        n = int(value)
    except (TypeError, ValueError):
        return None
    return n if 1 <= n <= MAX_COPIES else None


class Status:
    """Scanner and printer state, cached for a moment: every open page polls."""

    def __init__(self, scanner, printer):
        self.scanner, self.printer = scanner, printer
        self.lock = threading.Lock()
        self.value, self.at = None, 0.0

    def get(self):
        with self.lock:
            if self.value is None or time.time() - self.at > 2:
                self.value, self.at = self.probe(), time.time()
            return self.value

    def probe(self):
        return {"scanner": self.scanner_state(), "printer": self.printer_state(), "power": POWER.state()}

    def reachable(self):
        try:
            out = subprocess.run(["getent", "ahostsv4", self.scanner], capture_output=True, text=True, timeout=3).stdout
            ip = out.split()[0] if out.split() else None
            return bool(ip) and subprocess.run(["ping", "-c", "1", "-W", "1", ip], capture_output=True, timeout=3).returncode == 0
        except (OSError, subprocess.TimeoutExpired):
            return False

    def scanner_state(self):
        if JOBS.scanner.locked():
            return "busy"
        return "online" if self.reachable() else "offline"

    def printer_state(self):
        state, queue = "unknown", []
        try:
            out = subprocess.run(["lpstat", "-p", self.printer], capture_output=True, text=True, timeout=5).stdout
            if "disabled" in out:
                state = "disabled"
            elif "now printing" in out:
                state = "printing"
            elif "idle" in out:
                state = "idle"
            # lpq: Rank Owner Job File(s) Total Size
            out = subprocess.run(["lpq", "-P", self.printer], capture_output=True, text=True, timeout=5).stdout
            for line in out.splitlines():
                cols = line.split()
                if len(cols) >= 6 and cols[2].isdigit():
                    queue.append({"rank": cols[0], "id": int(cols[2]), "title": " ".join(cols[3:-2])})
        except (OSError, subprocess.TimeoutExpired):
            pass
        return {"state": state, "queue": queue}


CONVERT = threading.Lock()


def to_pdf(soffice, path, workdir):
    """A document as PDF through LibreOffice, or (None, error)."""
    if not soffice:
        return None, "Dokumente werden hier nicht unterstützt"
    # One conversion at a time, each with a throwaway profile.
    with CONVERT:
        try:
            result = subprocess.run(
                [soffice, "--headless", "--norestore", "--nolockcheck",
                 f"-env:UserInstallation=file://{workdir}/profile",
                 "--convert-to", "pdf", "--outdir", workdir, path],
                capture_output=True, text=True, timeout=CONVERT_TIMEOUT,
                env=dict(os.environ, HOME=workdir),
            )
        except subprocess.TimeoutExpired:
            return None, "Umwandeln in PDF dauerte zu lange"
    pdf = os.path.join(workdir, os.path.splitext(os.path.basename(path))[0] + ".pdf")
    if result.returncode != 0 or not os.path.exists(pdf):
        log(f"soffice failed: {result.stderr.strip()}")
        return None, "Konnte das Dokument nicht in PDF umwandeln"
    return pdf, None


def print_files(printer, soffice, files, copies, sides):
    results = []
    for name, kind, data in files:
        with tempfile.TemporaryDirectory(prefix="print-") as workdir:
            ext = kind if kind in ("pdf", "jpg", "png") else kind.lstrip(".")
            path = os.path.join(workdir, "upload." + ext)
            with open(path, "wb") as f:
                f.write(data)
            if kind not in ("pdf", "jpg", "png"):
                path, error = to_pdf(soffice, path, workdir)
                if error:
                    results.append({"name": name, "ok": False, "error": error})
                    continue
                kind = "pdf"
            cmd = ["lp", "-d", printer, "-t", (name or "Upload")[:120], "-n", str(copies), "-o", f"sides={sides}"]
            if kind != "pdf":
                cmd += ["-o", "fit-to-page", "-o", "media=A4"]
            result = subprocess.run(cmd + ["--", path], capture_output=True, text=True, timeout=60)
            thumb = thumbnail(path) if kind == "pdf" and result.returncode == 0 else None
        if result.returncode == 0:
            log(f"printed {name!r} x{copies}: {result.stdout.strip()}")
            m = re.search(r"request id is \S+-(\d+)", result.stdout)
            results.append({"name": name, "ok": True, "thumb": thumb, "job": m.group(1) if m else None})
        else:
            log(f"printing {name!r} failed: {result.stderr.strip()}")
            results.append({"name": name, "ok": False, "error": result.stderr.strip() or "lp failed"})
    return results


class Handler(BaseHTTPRequestHandler):
    server_version = "print-scan-web"
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        pass

    def send(self, status, body, ctype="application/json; charset=utf-8", headers=None):
        if not isinstance(body, bytes):
            body = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def office_user(self):
        return self.server.auth.user(self.cookie("__Host-office-session"))

    def cookie(self, name):
        try:
            cookies = SimpleCookie(self.headers.get("Cookie", ""))
            return cookies[name].value if name in cookies else ""
        except Exception:
            return ""

    def redirect(self, location, cookie=None):
        self.send_response(HTTPStatus.FOUND)
        self.send_header("Location", location)
        self.send_header("Cache-Control", "no-store")
        if cookie:
            self.send_header("Set-Cookie", cookie)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def auth_request(self, path):
        host = self.headers.get("Host", "").lower()
        if host not in self.server.auth.hosts:
            self.fail(HTTPStatus.BAD_REQUEST, "Unbekannter Host")
            return False
        if path == "/login":
            try:
                state, url = self.server.auth.login(host)
                self.redirect(url, f"__Host-office-flow={state}; Path=/; Max-Age=600; Secure; HttpOnly; SameSite=Lax")
            except Exception as error:
                log(f"OIDC login failed ({type(error).__name__})", "error")
                self.fail(HTTPStatus.BAD_GATEWAY, "Anmeldung derzeit nicht verfügbar")
            return False
        if path == "/auth/oidc/callback":
            params = parse_qs(urlsplit(self.path).query)
            try:
                session = self.server.auth.callback(host, params.get("state", [""])[0],
                                                    self.cookie("__Host-office-flow"), params.get("code", [""])[0])
                self.redirect("/", f"__Host-office-session={session}; Path=/; Max-Age=28800; Secure; HttpOnly; SameSite=Lax")
            except Exception as error:
                log(f"OIDC callback failed ({type(error).__name__})", "error")
                self.fail(HTTPStatus.FORBIDDEN, "Anmeldung fehlgeschlagen")
            return False
        # At home and over the VPNs (nginx lets in nothing else) the page needs
        # no login; only the scans filed on the server (/api/inbox) do. The
        # public gateways mark what they pass on (X-Office-Public, set there,
        # so the internet cannot drop it): that needs the login for everything.
        if not self.headers.get("X-Office-Public") or path in ASSETS or path in ("/sw.js", "/healthz") or self.office_user():
            return True
        if path.startswith("/api/"):
            self.fail(HTTPStatus.UNAUTHORIZED, "Nur nach der Anmeldung")
        else:
            self.redirect("/login")
        return False

    def fail(self, status, message):
        self.send(status, {"error": message})

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        path = urlsplit(self.path).path
        if not self.auth_request(path):
            return
        if path == "/":
            self.send(HTTPStatus.OK, self.server.page, "text/html; charset=utf-8",
                      {"Content-Security-Policy": "default-src 'self'; style-src 'unsafe-inline'; script-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; frame-src 'self' blob:; object-src 'self' blob:; worker-src 'self'"})
        elif path in ASSETS:
            try:
                with open(os.path.join(self.server.assets, path.lstrip("/")), "rb") as f:
                    data = f.read()
            except OSError:
                return self.fail(HTTPStatus.NOT_FOUND, "Nicht gefunden")
            self.send(HTTPStatus.OK, data, ASSETS[path], {"Cache-Control": "max-age=86400"})
        elif path.startswith("/pdfjs/"):
            root = os.path.realpath(os.path.join(self.server.assets, "pdfjs"))
            filename = os.path.realpath(os.path.join(root, path.removeprefix("/pdfjs/")))
            if not filename.startswith(root + os.sep):
                return self.fail(HTTPStatus.NOT_FOUND, "Nicht gefunden")
            try:
                with open(filename, "rb") as f:
                    data = f.read()
            except OSError:
                return self.fail(HTTPStatus.NOT_FOUND, "Nicht gefunden")
            ctype = mimetypes.guess_type(filename)[0] or "application/octet-stream"
            self.send(HTTPStatus.OK, data, ctype, {"Cache-Control": "max-age=86400"})
        elif path == "/sw.js":
            # Only so phones can show notifications (they need a service worker).
            self.send(HTTPStatus.OK, SERVICE_WORKER, "text/javascript; charset=utf-8", {"Cache-Control": "no-cache"})
        elif path == "/api/status":
            self.send(HTTPStatus.OK, dict(
                self.server.status.get(), jobs=JOBS.recent(),
                address=self.server.mail_address, documents=bool(self.server.soffice),
            ))
        elif path in ("/api", "/api/"):
            self.send(HTTPStatus.OK, API_HELP.encode(), "text/plain; charset=utf-8")
        elif path == "/api/log":
            try:
                after = int(parse_qs(urlsplit(self.path).query).get("after", ["0"])[0])
            except ValueError:
                after = 0
            entries, last = LOG.after(after)
            self.send(HTTPStatus.OK, {"entries": entries, "last": last})
        elif path.startswith("/api/jobs/") and path.endswith("/pdf"):
            self.send_pdf(JOBS.get(path.split("/")[3]))
        elif path.startswith("/api/jobs/"):
            job = JOBS.get(path.rsplit("/", 1)[-1])
            self.send(HTTPStatus.OK, public(job)) if job else self.fail(HTTPStatus.NOT_FOUND, "Unbekannter Auftrag")
        elif path.startswith("/api/inbox") and not self.office_user():
            self.fail(HTTPStatus.UNAUTHORIZED, "Nur nach der Anmeldung")
        elif path == "/api/inbox":
            try:
                limit = max(1, min(50, int(parse_qs(urlsplit(self.path).query).get("limit", ["20"])[0])))
            except ValueError:
                limit = 20
            self.send(HTTPStatus.OK, {"files": inbox_list(limit), "user": self.office_user()})
        elif path in ("/api/inbox/file", "/api/inbox/thumb"):
            name = parse_qs(urlsplit(self.path).query).get("name", [""])[0]
            pdf = inbox_path(name)
            if not pdf:
                return self.fail(HTTPStatus.NOT_FOUND, "Nicht (mehr) auf dem Server")
            if path.endswith("/thumb"):
                return self.send(HTTPStatus.OK, inbox_thumb(pdf))
            with open(pdf, "rb") as f:
                data = f.read()
            self.send(HTTPStatus.OK, data, "application/pdf",
                      {"Content-Disposition": f"inline; filename*=UTF-8''{quote(name)}", "Cache-Control": "private, max-age=3600"})
        elif path == "/healthz":
            self.send(HTTPStatus.OK, {"ok": True})
        else:
            self.fail(HTTPStatus.NOT_FOUND, "Nicht gefunden")

    def send_pdf(self, job):
        pdf = job and job.get("_pdf")
        if not pdf or job["state"] != "done" or not os.path.exists(pdf):
            return self.fail(HTTPStatus.NOT_FOUND, "Kein PDF (mehr) da")
        with open(pdf, "rb") as f:
            data = f.read()
        name = (job.get("name") or "scan") + ".pdf"
        ascii_name = name.encode("ascii", "replace").decode().replace("?", "_").replace('"', "")
        self.send(HTTPStatus.OK, data, "application/pdf",
                  {"Content-Disposition": f"attachment; filename=\"{ascii_name}\"; filename*=UTF-8''{quote(name)}"})

    def same_origin(self):
        # A page elsewhere must not print or mail through a visitor's
        # browser: browsers name the page a POST comes from, scripts (curl)
        # name none.
        if self.headers.get("Sec-Fetch-Site") not in (None, "same-origin", "none"):
            return False
        origin = self.headers.get("Origin")
        return origin is None or urlsplit(origin).netloc == self.headers.get("Host")

    def body(self):
        length = int(self.headers.get("Content-Length") or 0)
        if length > MAX_BODY:
            return None
        return self.rfile.read(length)

    def do_POST(self):
        path = urlsplit(self.path).path
        if not self.auth_request(path):
            self.close_connection = True
            return
        if not self.same_origin():
            return self.fail(HTTPStatus.FORBIDDEN, "Verboten")
        raw = self.body()
        if raw is None:
            self.close_connection = True
            return self.fail(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, "Zu groß (max. 25 MB pro Datei)")
        if path == "/api/print":
            return self.post_print(raw)
        if path == "/api/thumb":
            # A PDF's first page, for the file list before printing.
            if not raw.startswith(b"%PDF"):
                return self.fail(HTTPStatus.UNSUPPORTED_MEDIA_TYPE, "Nur PDFs")
            with tempfile.NamedTemporaryFile(prefix="thumb-", suffix=".pdf") as f:
                f.write(raw)
                f.flush()
                return self.send(HTTPStatus.OK, {"thumb": thumbnail(f.name)})
        try:
            body = json.loads(raw or b"{}")
            if not isinstance(body, dict):
                raise ValueError
        except ValueError:
            return self.fail(HTTPStatus.BAD_REQUEST, "Ungültige Anfrage")
        if path.startswith("/api/jobs/") and path.endswith("/cancel"):
            if not cancel_scan(path.split("/")[3]):
                return self.fail(HTTPStatus.CONFLICT, "Läuft nicht (mehr)")
            return self.send(HTTPStatus.OK, {"ok": True})
        if path == "/api/print/cancel":
            try:
                job_id = int(body.get("id"))
            except (TypeError, ValueError):
                return self.fail(HTTPStatus.BAD_REQUEST, "Welcher Auftrag?")
            err = cancel_print(self.server.printer, job_id)
            self.server.status.value = None
            return self.fail(HTTPStatus.FORBIDDEN, err) if err else self.send(HTTPStatus.OK, {"ok": True})
        if path == "/api/power":
            if not POWER.enabled():
                return self.fail(HTTPStatus.NOT_FOUND, "Keine Steckdose eingerichtet")
            on = bool(body.get("on"))
            if not on:
                st = self.server.status.get()
                if JOBS.scanner.locked() or st["printer"]["queue"] or st["printer"]["state"] == "printing":
                    return self.fail(HTTPStatus.CONFLICT, "Gerade wird gescannt oder gedruckt")
            try:
                POWER.set(on)
            except (OSError, ValueError) as e:
                log(f"Home Assistant: schalten fehlgeschlagen: {e}", "error")
                return self.fail(HTTPStatus.BAD_GATEWAY, "Home Assistant antwortet nicht")
            log(f"Steckdose {'eingeschaltet' if on else 'ausgeschaltet'} (Drucker & Scanner)")
            self.server.status.value = None
            return self.send(HTTPStatus.OK, {"power": "on" if on else "off"})
        keep = bool(body.get("keep", True)) and bool(INBOX)
        if path == "/api/scan/pdf":
            job = start_scan("pdf", "Scan als PDF", ["scan-pdf", *scan_flags(body)], keep)
        elif path == "/api/scan/mail":
            to = str(body.get("to", "")).strip()
            if len(to) > 254 or not EMAIL.match(to):
                return self.fail(HTTPStatus.BAD_REQUEST, "Bitte eine gültige Mail-Adresse angeben")
            job = start_scan("mail", f"Scan an {to}", ["scan-mail", *scan_flags(body), to], keep)
        elif path == "/api/scan/copy":
            copies = copies_of(body.get("copies", 1))
            if copies is None:
                return self.fail(HTTPStatus.BAD_REQUEST, f"1 bis {MAX_COPIES} Kopien")
            cmd = ["scan-copy", "-n", str(copies), *scan_flags(body)]
            if body.get("onesided"):
                cmd.append("-1")
            job = start_scan("copy", f"{copies}× kopieren", cmd, keep)
        else:
            return self.fail(HTTPStatus.NOT_FOUND, "Nicht gefunden")
        if job is None:
            return self.fail(HTTPStatus.CONFLICT, "Der Scanner ist gerade beschäftigt")
        if parse_qs(urlsplit(self.path).query).get("wait") not in (None, ["0"]):
            job = JOBS.wait(job["id"])
            if job["state"] == "done" and job["kind"] == "pdf":
                return self.send_pdf(job)
            return self.send(HTTPStatus.OK if job["state"] == "done" else HTTPStatus.INTERNAL_SERVER_ERROR, public(job))
        self.send(HTTPStatus.ACCEPTED, public(job))

    def post_print(self, raw):
        ctype = self.headers.get("Content-Type", "")
        if not ctype.startswith("multipart/form-data"):
            return self.fail(HTTPStatus.BAD_REQUEST, "Ungültige Anfrage")
        msg = BytesParser(policy=policy.HTTP).parsebytes(
            b"Content-Type: " + ctype.encode() + b"\r\nMIME-Version: 1.0\r\n\r\n" + raw
        )
        fields, files = {}, []
        for part in msg.iter_parts():
            name = part.get_param("name", header="content-disposition")
            data = part.get_payload(decode=True) or b""
            if part.get_filename() is not None:
                if not data:
                    continue
                filename = os.path.basename(part.get_filename())
                kind = next((k for magic, k in MAGIC if data.startswith(magic)), None)
                ext = os.path.splitext(filename.lower())[1]
                if kind is None and ext in DOCUMENTS and self.server.soffice:
                    kind = ext
                if kind is None:
                    return self.fail(HTTPStatus.UNSUPPORTED_MEDIA_TYPE, f"{filename}: kann ich nicht drucken (PDF, Bilder, Word, LibreOffice, Text)")
                if len(data) > MAX_FILE:
                    return self.fail(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, f"{filename}: zu groß (max. 25 MB)")
                files.append((filename, kind, data))
            elif name:
                fields[name] = data.decode(errors="replace")
        if not files:
            return self.fail(HTTPStatus.BAD_REQUEST, "Keine Datei ausgewählt")
        if len(files) > MAX_FILES:
            return self.fail(HTTPStatus.BAD_REQUEST, f"Höchstens {MAX_FILES} Dateien auf einmal")
        copies = copies_of(fields.get("copies", "1"))
        if copies is None:
            return self.fail(HTTPStatus.BAD_REQUEST, f"1 bis {MAX_COPIES} Kopien")
        sides = "one-sided" if fields.get("onesided") == "1" else "two-sided-long-edge"
        log(f"Drucken: {', '.join(f[0] for f in files)} ({copies}×, {'einseitig' if sides == 'one-sided' else 'beidseitig'})")
        results = print_files(self.server.printer, self.server.soffice, files, copies, sides)
        self.server.status.value = None
        ok = all(r["ok"] for r in results)
        self.send(HTTPStatus.OK if ok else HTTPStatus.BAD_GATEWAY, {"results": results})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--listen", default="127.0.0.1:8797", help="HOST:PORT")
    parser.add_argument("--printer", default="bro", help="CUPS queue")
    parser.add_argument("--scanner", default="scanner.lan", help="scanner host name")
    parser.add_argument("--mail-address", default="", help="print-by-mail address, shown on the page")
    parser.add_argument("--soffice", default="", help="LibreOffice's soffice, to print documents (empty: PDFs and images only)")
    parser.add_argument("--page", required=True, help="index.html")
    parser.add_argument("--ha-url", default="", help="Home Assistant URL, for the power socket")
    parser.add_argument("--ha-token-file", default="", help="file with a Home Assistant token")
    parser.add_argument("--inbox", default=os.environ.get("SCAN_INBOX") or os.path.expanduser("~/Documents/Incoming/local"),
                        help="where scans are also filed (keep); empty: never")
    parser.add_argument("--power-switch", default="", help="the printer/scanner socket's switch entity")
    parser.add_argument("--oidc-issuer", required=True, help="OIDC issuer URL")
    parser.add_argument("--oidc-host", action="append", required=True, help="allowed public hostname")
    parser.add_argument("--oidc-group", default="office-users", help="required group")
    args = parser.parse_args()

    host, port = args.listen.rsplit(":", 1)
    server = ThreadingHTTPServer((host, int(port)), Handler)
    server.daemon_threads = True
    server.printer = args.printer
    server.mail_address = args.mail_address
    server.soffice = args.soffice
    server.auth = OfficeAuth(args.oidc_issuer, args.oidc_host, args.oidc_group)
    global POWER, STATUS, INBOX
    INBOX = args.inbox
    POWER = Power(args.ha_url, args.ha_token_file, args.power_switch)
    STATUS = server.status = Status(args.scanner, args.printer)
    with open(args.page, "rb") as f:
        server.page = f.read()
    server.assets = os.path.dirname(os.path.abspath(args.page))

    def expire():
        while True:
            time.sleep(300)
            JOBS.expire()

    threading.Thread(target=expire, daemon=True).start()
    log(f"listening on {args.listen}")
    server.serve_forever()


if __name__ == "__main__":
    main()
