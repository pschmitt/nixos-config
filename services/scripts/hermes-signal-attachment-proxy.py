"""Translate guest attachment paths to Signal data URIs."""

import base64
import asyncio
import logging
import mimetypes
import os
import re
import stat
from pathlib import Path
from urllib.parse import quote

import aiohttp
from aiohttp import web

UPSTREAM = os.environ["SIGNAL_RELAY_URL"]
KEY = (
    (Path(os.environ["CREDENTIALS_DIRECTORY"]) / "relay-key")
    .read_text()
    .strip()
)
ROOTS = [
    Path(path).resolve() for path in os.environ["SIGNAL_MEDIA_DIRS"].split(":")
]
MAX_FILE = 100 * 1024 * 1024
MAX_TOTAL = 110 * 1024 * 1024
CLIENT = web.AppKey("client", aiohttp.ClientSession)


@web.middleware
async def transport_errors(request, handler):
    try:
        return await handler(request)
    except (aiohttp.ClientError, asyncio.TimeoutError) as error:
        logging.warning("Signal relay error: %s", type(error).__name__)
        raise web.HTTPBadGateway(text="Signal transport unavailable") from None


def read_attachment(value):
    if not isinstance(value, str) or not value.startswith("/"):
        raise ValueError("Expected an absolute local attachment path")
    path = Path(value).resolve(strict=True)
    if not any(path.is_relative_to(root) for root in ROOTS):
        raise ValueError("Attachment outside household media directories")
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as file:
        opened = Path(os.readlink(f"/proc/self/fd/{fd}"))
        if not any(opened.is_relative_to(root) for root in ROOTS):
            raise ValueError("Attachment outside household media directories")
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_FILE:
            raise ValueError("Attachment is not a supported file")
        data = file.read(MAX_FILE + 1)
        if len(data) > MAX_FILE:
            raise ValueError("Attachment is too large")
    filename = quote(path.name, safe="-_.")
    mime = mimetypes.guess_type(path.name)[0] or "application/octet-stream"
    if not re.fullmatch(r"[A-Za-z0-9.+-]+/[A-Za-z0-9.+-]+", mime):
        mime = "application/octet-stream"
    encoded = base64.b64encode(data).decode("ascii")
    return f"data:{mime};filename={filename};base64,{encoded}", len(data)


def convert_attachments(body):
    if not isinstance(body, dict) or body.get("method") != "send":
        return body
    params = body.get("params")
    if not isinstance(params, dict) or "attachments" not in params:
        return body
    files = params["attachments"]
    if not isinstance(files, list) or not 1 <= len(files) <= 32:
        raise ValueError("Invalid attachment list")
    converted = []
    total = 0
    for path in files:
        attachment, size = read_attachment(path)
        total += size
        if total > MAX_TOTAL:
            raise ValueError("Attachments exceed the message size limit")
        converted.append(attachment)
    return {**body, "params": {**params, "attachments": converted}}


async def client_session(app):
    async with aiohttp.ClientSession(
        timeout=aiohttp.ClientTimeout(total=None),
        headers={"Authorization": f"Bearer {KEY}"},
        read_bufsize=1024 * 1024,
    ) as client:
        app[CLIENT] = client
        yield


async def rpc(request):
    try:
        body = convert_attachments(await request.json())
    except (ValueError, OSError):
        return web.json_response(
            {"error": "Attachment or request rejected"}, status=400
        )
    async with request.app[CLIENT].post(
        f"{UPSTREAM}/api/v1/rpc",
        json=body,
        timeout=aiohttp.ClientTimeout(total=240),
    ) as response:
        return web.Response(
            status=response.status,
            body=await response.read(),
            content_type="application/json",
        )


async def check(request):
    async with request.app[CLIENT].get(
        f"{UPSTREAM}/api/v1/check", timeout=aiohttp.ClientTimeout(total=10)
    ) as response:
        return web.Response(status=response.status)


async def events(request):
    async with request.app[CLIENT].get(
        f"{UPSTREAM}/api/v1/events",
        params=request.query,
        headers={"Accept": "text/event-stream"},
    ) as upstream:
        if upstream.status != 200:
            return web.Response(status=upstream.status)
        stream = web.StreamResponse(
            headers={"Content-Type": "text/event-stream"}
        )
        await stream.prepare(request)
        try:
            async for chunk in upstream.content.iter_any():
                await stream.write(chunk)
        except (ConnectionResetError, aiohttp.ClientError):
            pass
        return stream


def main():
    if not KEY:
        raise RuntimeError("Missing household Signal relay key")
    app = web.Application(
        middlewares=[transport_errors], client_max_size=1024 * 1024
    )
    app.cleanup_ctx.append(client_session)
    app.router.add_get("/api/v1/check", check)
    app.router.add_get("/api/v1/events", events)
    app.router.add_post("/api/v1/rpc", rpc)
    web.run_app(app, host="127.0.0.1", port=8712, access_log=None)


if __name__ == "__main__":
    main()
