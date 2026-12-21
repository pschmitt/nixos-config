"""Filter a shared signal-cli account into main and household gateways."""

import asyncio
import hashlib
import hmac
import json
import logging
import os
import re
import socket
import time
from collections import OrderedDict
from pathlib import Path
from urllib.parse import unquote

import aiohttp
from aiohttp import web

LOG = logging.getLogger(__name__)
UPSTREAM = os.environ.get("SIGNAL_UPSTREAM", "http://127.0.0.1:8712")
ROLE = os.environ["SIGNAL_RELAY_ROLE"]
CREDENTIALS = Path(os.environ["CREDENTIALS_DIRECTORY"])
MAX_BODY = 160 * 1024 * 1024
MAX_FILE = 100 * 1024 * 1024
ATTACHMENT_TTL = 3600
ATTACHMENT_LIMIT = 4096
DATA_URI = re.compile(r"^data:[^,;\s]+(?:;filename=[^,;\r\n]+)?;base64,$")
CLIENT = web.AppKey("client", aiohttp.ClientSession)


def credential(name):
    value = (CREDENTIALS / name).read_text().strip()
    if not value:
        raise RuntimeError(f"Missing Signal relay credential: {name}")
    return value


def identity(value):
    if not isinstance(value, str):
        return None
    result = value.strip().lower().removeprefix("aci:")
    return result or None


def identity_set(*values):
    return {value for item in values if (value := identity(item))}


def contact_identities(contact):
    if not isinstance(contact, dict):
        return set()
    profile = contact.get("profile") or {}
    if not isinstance(profile, dict):
        profile = {}
    return identity_set(
        contact.get("number"),
        contact.get("recipient"),
        contact.get("uuid"),
        contact.get("serviceId"),
        profile.get("serviceId"),
        profile.get("uuid"),
    )


class RoutePolicy:
    def __init__(self, account, allowed, household, groups):
        self.account = account
        self.household_number = identity(household)
        self.allowed = {identity(item) for item in allowed if identity(item)}
        if self.household_number not in self.allowed or "*" in self.allowed:
            raise RuntimeError(
                "Signal requires an explicit household allowlist"
            )
        self.groups = set(groups)
        if "*" in self.groups:
            raise RuntimeError("Signal requires an explicit group allowlist")
        self.household = {self.household_number}
        self.main = self.allowed - self.household
        self.bot = identity_set(account)

    def update_contacts(self, contacts):
        household = {self.household_number}
        main = self.allowed - household
        bot = identity_set(self.account)
        for contact in contacts:
            aliases = contact_identities(contact)
            if self.household_number in aliases:
                household.update(aliases)
            elif aliases & main:
                main.update(aliases)
            elif aliases & bot:
                bot.update(aliases)
        if main & household or bot & (main | household):
            raise RuntimeError("Conflicting Signal sender aliases")
        self.main, self.household, self.bot = main, household, bot

    def route(self, event):
        if not isinstance(event, dict):
            return None, None
        envelope = event.get("envelope", event)
        if not isinstance(envelope, dict):
            return None, None
        senders = identity_set(
            envelope.get("sourceNumber"),
            envelope.get("sourceUuid"),
            envelope.get("source"),
        )
        if not senders:
            return None, None
        sync = envelope.get("syncMessage")
        if isinstance(sync, dict):
            sent = sync.get("sentMessage") or {}
            # Only preserve the owner's Note to Self. Other sync messages
            # include the household assistant's outbound echoes.
            destination = identity(
                sent.get("destinationNumber") or sent.get("destination")
            )
            if (
                senders & self.bot
                and destination in self.bot
                and not sent.get("groupInfo")
            ):
                return "main", sent
            return None, None
        message = envelope.get("dataMessage") or (
            envelope.get("editMessage") or {}
        ).get("dataMessage")
        if not isinstance(message, dict):
            return None, None
        group = (message.get("groupInfo") or {}).get("groupId")
        if group and group not in self.groups:
            return None, None
        household = bool(senders & self.household)
        main = bool(senders & self.main)
        if household == main or senders & self.bot:
            return None, None
        return ("household" if household else "main"), message


POLICY = RoutePolicy(
    credential("account"),
    [part.strip() for part in credential("allowed-users").split(",")],
    credential("household-user"),
    [part.strip() for part in credential("group-allowed-users").split(",")],
)
KEY = credential("household-key") if ROLE == "household" else None
ATTACHMENTS = OrderedDict()
SEEN = OrderedDict()
LAST_EVENT_ID = None
EVENT_LOCK = asyncio.Lock()


async def session_context(app):
    async with aiohttp.ClientSession(
        timeout=aiohttp.ClientTimeout(total=None),
        read_bufsize=1024 * 1024,
    ) as client:
        app[CLIENT] = client
        yield


@web.middleware
async def authenticate(request, handler):
    if KEY is not None and not hmac.compare_digest(
        request.headers.get("Authorization", "").encode(),
        f"Bearer {KEY}".encode(),
    ):
        raise web.HTTPUnauthorized()
    return await handler(request)


@web.middleware
async def transport_errors(request, handler):
    try:
        return await handler(request)
    except (aiohttp.ClientError, asyncio.TimeoutError, RuntimeError) as error:
        LOG.warning("Signal transport error: %s", type(error).__name__)
        raise web.HTTPBadGateway(text="Signal transport unavailable") from None


async def backend_rpc(client, method, params, request_id):
    body = {
        "jsonrpc": "2.0",
        "id": request_id,
        "method": method,
        "params": params,
    }
    timeout = aiohttp.ClientTimeout(total=240)
    async with client.post(
        f"{UPSTREAM}/api/v1/rpc", json=body, timeout=timeout
    ) as response:
        return response.status, await response.json(content_type=None)


async def refresh_contacts(client):
    status, result = await backend_rpc(
        client,
        "listContacts",
        {"account": POLICY.account, "allRecipients": True},
        "relay-contacts",
    )
    if status != 200 or not isinstance(result.get("result"), list):
        raise web.HTTPBadGateway(text="Signal contact lookup failed")
    POLICY.update_contacts(result["result"])
    return result


def remember_attachments(message):
    now = time.monotonic()
    for attachment in message.get("attachments") or []:
        attachment_id = (
            attachment.get("id") if isinstance(attachment, dict) else None
        )
        if isinstance(attachment_id, str) and attachment_id:
            ATTACHMENTS.pop(attachment_id, None)
            ATTACHMENTS[attachment_id] = now
    while ATTACHMENTS and (
        len(ATTACHMENTS) > ATTACHMENT_LIMIT
        or next(iter(ATTACHMENTS.values())) < now - ATTACHMENT_TTL
    ):
        ATTACHMENTS.popitem(last=False)


async def check(request):
    async with request.app[CLIENT].get(
        f"{UPSTREAM}/api/v1/check", timeout=aiohttp.ClientTimeout(total=10)
    ) as response:
        return web.Response(status=response.status)


async def events(request):
    if EVENT_LOCK.locked():
        raise web.HTTPConflict(text="Signal event stream already connected")
    async with EVENT_LOCK:
        return await stream_events(request)


async def stream_events(request):
    global LAST_EVENT_ID
    if request.query.get("account") != POLICY.account:
        raise web.HTTPForbidden()
    client = request.app[CLIENT]
    await refresh_contacts(client)
    headers = {"Accept": "text/event-stream"}
    if LAST_EVENT_ID:
        headers["Last-Event-ID"] = LAST_EVENT_ID
    async with client.get(
        f"{UPSTREAM}/api/v1/events",
        params={"account": POLICY.account},
        headers=headers,
    ) as upstream:
        if upstream.status != 200:
            raise web.HTTPBadGateway()
        stream = web.StreamResponse(
            headers={"Content-Type": "text/event-stream"}
        )
        await stream.prepare(request)
        event_id = None
        try:
            async for line in upstream.content:
                if line.startswith(b"id:"):
                    event_id = line[3:].strip().decode()
                    continue
                if line.startswith(b":"):
                    await stream.write(b": keepalive\n\n")
                    continue
                if not line.startswith(b"data:"):
                    continue
                payload = line[5:].strip()
                try:
                    event = json.loads(payload)
                    route, message = POLICY.route(event)
                except (ValueError, TypeError, AttributeError):
                    route, message = None, None
                fingerprint = hashlib.sha256(payload).digest()
                if route == ROLE and fingerprint not in SEEN:
                    remember_attachments(message)
                    await stream.write(b"data: " + payload + b"\n\n")
                    SEEN[fingerprint] = True
                    while len(SEEN) > ATTACHMENT_LIMIT:
                        SEEN.popitem(last=False)
                else:
                    await stream.write(b": filtered\n\n")
                if event_id:
                    LAST_EVENT_ID = event_id
                event_id = None
        except (ConnectionResetError, aiohttp.ClientError):
            pass
        return stream


def household_target(params):
    group = params.get("groupId")
    recipients = params.get("recipient")
    if group is not None:
        return (
            recipients is None
            and isinstance(group, str)
            and group in POLICY.groups
        )
    return (
        isinstance(recipients, list)
        and len(recipients) == 1
        and identity(recipients[0]) in POLICY.household
    )


def validate_data_attachments(attachments):
    if not isinstance(attachments, list) or not 1 <= len(attachments) <= 32:
        return False
    for attachment in attachments:
        if not isinstance(attachment, str):
            return False
        prefix, sep, body = attachment.partition(",")
        if not sep or not DATA_URI.fullmatch(prefix + sep) or not body:
            return False
        if ";filename=" in prefix:
            filename = unquote(
                prefix.split(";filename=", 1)[1].removesuffix(";base64")
            )
            if (
                not filename
                or filename in {".", ".."}
                or any(c in filename for c in "/\\\x00\r\n")
            ):
                return False
        if (
            len(body) % 4
            or len(body) > (MAX_FILE + 2) // 3 * 4
            or not re.fullmatch(r"[A-Za-z0-9+/]+={0,2}", body)
        ):
            return False
    return True


def check_household_rpc(method, params):
    permitted = {
        "listContacts": {"account", "allRecipients"},
        "getContact": {"account", "contactAddress"},
        "getAttachment": {"account", "id"},
        "send": {
            "account",
            "recipient",
            "groupId",
            "message",
            "textStyle",
            "textStyles",
            "attachments",
        },
        "sendTyping": {"account", "recipient", "groupId", "stop"},
        "sendReaction": {
            "account",
            "recipient",
            "groupId",
            "emoji",
            "targetAuthor",
            "targetTimestamp",
            "remove",
        },
    }
    if method not in permitted or not set(params) <= permitted[method]:
        return False
    if method == "getContact":
        return (
            identity(params.get("contactAddress"))
            in POLICY.household | POLICY.bot
        )
    if method == "getAttachment":
        attachment_id = params.get("id")
        timestamp = (
            ATTACHMENTS.get(attachment_id)
            if isinstance(attachment_id, str)
            else None
        )
        return (
            timestamp is not None
            and time.monotonic() - timestamp <= ATTACHMENT_TTL
        )
    if method == "listContacts":
        return True
    if not household_target(params):
        return False
    if (
        method == "sendReaction"
        and identity(params.get("targetAuthor")) not in POLICY.household
    ):
        return False
    return "attachments" not in params or validate_data_attachments(
        params["attachments"]
    )


async def rpc(request):
    try:
        body = await request.json()
    except ValueError:
        raise web.HTTPBadRequest()
    if (
        not isinstance(body, dict)
        or body.get("jsonrpc") != "2.0"
        or "id" not in body
    ):
        raise web.HTTPBadRequest()
    method, params = body.get("method"), body.get("params")
    if (
        not isinstance(method, str)
        or not isinstance(params, dict)
        or params.get("account") != POLICY.account
    ):
        raise web.HTTPForbidden()
    if ROLE == "household" and not check_household_rpc(method, params):
        raise web.HTTPForbidden(
            text="Signal operation outside household scope"
        )
    client = request.app[CLIENT]
    status, result = await backend_rpc(client, method, params, body["id"])
    if (
        ROLE == "household"
        and method == "listContacts"
        and isinstance(result.get("result"), list)
    ):
        POLICY.update_contacts(result["result"])
        result["result"] = [
            contact
            for contact in result["result"]
            if contact_identities(contact) & (POLICY.household | POLICY.bot)
        ]
    return web.json_response(result, status=status)


def main():
    if ROLE not in {"main", "household"}:
        raise RuntimeError("Invalid Signal relay role")
    logging.basicConfig(level=logging.INFO)
    app = web.Application(
        middlewares=[transport_errors, authenticate], client_max_size=MAX_BODY
    )
    app.cleanup_ctx.append(session_context)
    app.router.add_get("/api/v1/check", check)
    app.router.add_get("/api/v1/events", events)
    app.router.add_post("/api/v1/rpc", rpc)
    web.run_app(app, sock=socket.socket(fileno=3), access_log=None)


if __name__ == "__main__":
    main()
