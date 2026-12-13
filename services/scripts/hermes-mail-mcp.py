"""MCP server with one tool, send_email, for a Hermes profile's own mailbox.

Hermes' email platform only replies to incoming mail and has no
agent-callable send tool, so a profile that must write to anyone gets this
server instead. Configured by environment:

  MAIL_ADDRESS        sender address and SMTP login
  MAIL_FROM_NAME      display name in From: (optional)
  MAIL_PASSWORD_FILE  file holding the SMTP password
  MAIL_SMTP_HOST      SMTP host (implicit TLS)
  MAIL_SMTP_PORT      SMTP port (default 465)
"""

import os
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

mcp = MCPServer("mail")


def _addresses(value: list[str] | None) -> list[str]:
    return [a.strip() for a in (value or []) if a and a.strip()]


@mcp.tool()
def send_email(
    to: list[str],
    subject: str,
    body: str,
    cc: list[str] | None = None,
    bcc: list[str] | None = None,
    reply_to: str | None = None,
) -> str:
    """Send a plain-text email from this assistant's own mailbox.

    Args:
        to: recipient addresses.
        subject: subject line.
        body: plain-text message body.
        cc: optional Cc addresses.
        bcc: optional Bcc addresses (not shown to other recipients).
        reply_to: optional Reply-To address.
    """
    to, cc, bcc = _addresses(to), _addresses(cc), _addresses(bcc)
    if not to:
        raise ValueError("at least one recipient in 'to' is required")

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

    with open(PASSWORD_FILE, encoding="utf-8") as f:
        password = f.read().strip()
    with smtplib.SMTP_SSL(
        SMTP_HOST, SMTP_PORT, context=ssl.create_default_context(), timeout=30
    ) as smtp:
        smtp.login(ADDRESS, password)
        refused = smtp.send_message(msg, to_addrs=to + cc + bcc)

    sent = [a for a in to + cc + bcc if a not in refused]
    result = f"Sent {msg['Message-ID']} to {', '.join(sent)}"
    if refused:
        result += f"; refused: {', '.join(refused)}"
    return result


if __name__ == "__main__":
    mcp.run()
