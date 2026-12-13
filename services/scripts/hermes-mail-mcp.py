"""MCP server with one tool, send_email, for a Hermes profile's own mailbox.

Hermes' email platform only replies to incoming mail and has no
agent-callable send tool, so a profile that must write to anyone gets this
server instead. Configured by environment:

  MAIL_ADDRESS        sender address and SMTP login
  MAIL_FROM_NAME      display name in From: (optional)
  MAIL_PASSWORD_FILE  file holding the SMTP password
  MAIL_SMTP_HOST      SMTP host (implicit TLS)
  MAIL_SMTP_PORT      SMTP port (default 465)
  MAIL_ATTACH_DIRS    colon-separated directories attachments may come
                      from (the profile's uploads); none means no attachments
  MAIL_ATTACH_BASE    directory relative attachment paths start from
                      (default: $HOME)
"""

import mimetypes
import os
import re
import smtplib
import ssl
from email.message import EmailMessage
from email.utils import formataddr, make_msgid

from mcp.server.mcpserver import MCPServer

ADDRESS = os.environ["MAIL_ADDRESS"]
FROM_NAME = os.environ.get("MAIL_FROM_NAME", "")
SMTP_HOST = os.environ["MAIL_SMTP_HOST"]
SMTP_PORT = int(os.environ.get("MAIL_SMTP_PORT", "465"))
PASSWORD_FILE = os.environ["MAIL_PASSWORD_FILE"]
ATTACH_DIRS = [
    os.path.realpath(d) for d in os.environ.get("MAIL_ATTACH_DIRS", "").split(":") if d
]
ATTACH_BASE = os.environ.get("MAIL_ATTACH_BASE") or os.path.expanduser("~")
MAX_ATTACH_BYTES = 25 * 1024 * 1024

mcp = MCPServer("mail")


def _addresses(value: list[str] | None) -> list[str]:
    return [a.strip() for a in (value or []) if a and a.strip()]


def _filename(path: str) -> str:
    """The upload's original name, without Hermes' "web-<id>-" prefix."""
    return re.sub(r"^[a-z]+-[0-9a-f]{16}-", "", os.path.basename(path))


def _attachment(ref: str) -> str:
    """Resolve an attachment reference to a file inside ATTACH_DIRS."""
    path = ref.strip().removeprefix("@file:")
    path = os.path.realpath(os.path.join(ATTACH_BASE, os.path.expanduser(path)))
    if not any(os.path.commonpath([path, d]) == d for d in ATTACH_DIRS):
        raise ValueError(
            f"attachment {ref!r} is not a file from this chat's uploads; "
            f"only files under {', '.join(ATTACH_DIRS) or '(none)'} can be sent"
        )
    if not os.path.isfile(path):
        raise ValueError(f"attachment {ref!r} does not exist")
    return path


@mcp.tool()
def send_email(
    to: list[str],
    subject: str,
    body: str,
    cc: list[str] | None = None,
    bcc: list[str] | None = None,
    reply_to: str | None = None,
    attachments: list[str] | None = None,
) -> str:
    """Send a plain-text email, optionally with files attached, from this
    assistant's own mailbox.

    Args:
        to: recipient addresses.
        subject: subject line.
        body: plain-text message body.
        cc: optional Cc addresses.
        bcc: optional Bcc addresses (not shown to other recipients).
        reply_to: optional Reply-To address.
        attachments: optional files to attach, given as the paths of files
            shared in this chat (the "@file:..." reference or its path).
    """
    to, cc, bcc = _addresses(to), _addresses(cc), _addresses(bcc)
    if not to:
        raise ValueError("at least one recipient in 'to' is required")
    files = [_attachment(a) for a in attachments or [] if a and a.strip()]
    if sum(os.path.getsize(f) for f in files) > MAX_ATTACH_BYTES:
        raise ValueError("attachments exceed 25 MiB in total")

    msg = EmailMessage()
    msg["From"] = formataddr((FROM_NAME, ADDRESS)) if FROM_NAME else ADDRESS
    msg["To"] = ", ".join(to)
    if cc:
        msg["Cc"] = ", ".join(cc)
    if reply_to:
        msg["Reply-To"] = reply_to
    msg["Subject"] = subject
    msg["Message-ID"] = make_msgid(domain=ADDRESS.rpartition("@")[2])
    msg.set_content(body)
    for path in files:
        ctype, encoding = mimetypes.guess_type(path)
        if ctype is None or encoding is not None:
            ctype = "application/octet-stream"
        maintype, subtype = ctype.split("/", 1)
        with open(path, "rb") as f:
            msg.add_attachment(
                f.read(),
                maintype=maintype,
                subtype=subtype,
                filename=_filename(path),
            )

    with open(PASSWORD_FILE, encoding="utf-8") as f:
        password = f.read().strip()
    with smtplib.SMTP_SSL(
        SMTP_HOST, SMTP_PORT, context=ssl.create_default_context(), timeout=30
    ) as smtp:
        smtp.login(ADDRESS, password)
        refused = smtp.send_message(msg, to_addrs=to + cc + bcc)

    sent = [a for a in to + cc + bcc if a not in refused]
    result = f"Sent {msg['Message-ID']} to {', '.join(sent)}"
    if files:
        result += f" with {', '.join(_filename(f) for f in files)}"
    if refused:
        result += f"; refused: {', '.join(refused)}"
    return result


if __name__ == "__main__":
    mcp.run()
