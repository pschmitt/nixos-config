"""MCP server that hands a Hermes profile the latest scan of the ScanSnap.

The Scan button on the scanner (scan-listen on fnuc) writes PDFs named
scan-<date>_<time>.pdf, which Syncthing copies to this host. This server
offers the newest of them, if it is recent, as a copy inside the profile's
home, so the profile can send it in its chat (MEDIA:<path>) or attach it to
a mail. Nothing older and no other file of the folder is reachable.
Configured by environment:

  SCAN_SOURCE_DIR     folder the scans arrive in (read-only here)
  SCAN_COPY_DIR       where the copy goes (keep it in MAIL_ATTACH_DIRS)
  SCAN_ATTACH_BASE    directory @file: references are relative to
  SCAN_MAX_AGE_HOURS  newest scan this old or older is not offered (default 4)
"""

import datetime
import os
import re
import shutil

from mcp.server.mcpserver import MCPServer

SOURCE_DIR = os.environ["SCAN_SOURCE_DIR"]
COPY_DIR = os.environ["SCAN_COPY_DIR"]
ATTACH_BASE = os.environ.get("SCAN_ATTACH_BASE") or os.path.expanduser("~")
MAX_AGE = datetime.timedelta(hours=float(os.environ.get("SCAN_MAX_AGE_HOURS", "4")))
NAME_RE = re.compile(r"^scan-[0-9][0-9._-]*\.pdf$")
PAGE_RE = re.compile(rb"/Type\s*/Page(?![a-zA-Z])")

mcp = MCPServer("scans")


def _newest():
    """Newest scan in SOURCE_DIR as (name, mtime), or None."""
    best = None
    try:
        entries = list(os.scandir(SOURCE_DIR))
    except OSError:
        return None
    for entry in entries:
        if not NAME_RE.match(entry.name) or not entry.is_file(follow_symlinks=False):
            continue
        mtime = entry.stat(follow_symlinks=False).st_mtime
        if best is None or mtime > best[1]:
            best = (entry.name, mtime)
    return best


def _ago(delta):
    minutes = int(delta.total_seconds() // 60)
    if minutes < 60:
        return f"{minutes} min ago"
    return f"{minutes // 60} h {minutes % 60} min ago"


@mcp.tool()
def latest_scan() -> str:
    """Get the PDF of the most recent scan from the ScanSnap scanner.

    Use this when the user asks for the paper they just scanned ("send me
    the scan", "the PDF I scanned", "what I just put through the scanner").
    Only a scan from the last few hours is offered; older ones are gone.

    On success it returns the file's details and two references:
    - to send the PDF in this chat, put the MEDIA: line it gives on its own
      line in your reply;
    - to send it by mail (only when the user asks for mail), pass the
      @file: reference as an attachment to send_email.
    The scan comes from a shared household scanner, so say when it was
    scanned and let the user check it is the right paper.
    """
    newest = _newest()
    now = datetime.datetime.now().astimezone()
    if newest is None:
        return "There is no scan at all. Ask the user to press the Scan button on the scanner first."
    name, mtime = newest
    scanned = datetime.datetime.fromtimestamp(mtime).astimezone()
    age = now - scanned
    if age >= MAX_AGE:
        hours = MAX_AGE.total_seconds() / 3600
        return (
            f"There is no scan from the last {hours:g} hours (the newest is from "
            f"{scanned:%d %b %Y, %H:%M}, {_ago(age)}). Ask the user to scan the paper "
            "again with the Scan button on the scanner."
        )
    os.makedirs(COPY_DIR, mode=0o750, exist_ok=True)
    for old in os.listdir(COPY_DIR):
        if NAME_RE.match(old) and old != name:
            os.unlink(os.path.join(COPY_DIR, old))
    copy = os.path.join(COPY_DIR, name)
    shutil.copyfile(os.path.join(SOURCE_DIR, name), copy)
    with open(copy, "rb") as fh:
        pages = len(PAGE_RE.findall(fh.read()))
    size_kb = os.path.getsize(copy) / 1024
    return "\n".join(
        [
            f"Latest scan: {name}",
            f"Scanned: {scanned:%d %b %Y, %H:%M} ({_ago(age)})",
            f"Pages: {pages or 'unknown'}",
            f"Size: {size_kb:.0f} KB",
            f"To send it in this chat, put this line in your reply: MEDIA:{copy}",
            f"Mail attachment reference: @file:{os.path.relpath(copy, ATTACH_BASE)}",
        ]
    )


if __name__ == "__main__":
    mcp.run()
