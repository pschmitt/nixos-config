"""Expose only Stricknani's model to the importer over its private link."""

import hmac
import os
import socket
from pathlib import Path

import aiohttp
from aiohttp import web


MODEL = os.environ["MODEL"]
UPSTREAM = os.environ["UPSTREAM"]
CREDENTIALS = Path(os.environ["CREDENTIALS_DIRECTORY"])
IMPORTER_KEY = (CREDENTIALS / "importer-key").read_text().strip()
UPSTREAM_KEY = (CREDENTIALS / "upstream-key").read_text().strip()
CLIENT = web.AppKey("client", aiohttp.ClientSession)


async def client_session(app: web.Application):
    timeout = aiohttp.ClientTimeout(total=180)
    headers = {"Authorization": f"Bearer {UPSTREAM_KEY}"}
    async with aiohttp.ClientSession(
        timeout=timeout, headers=headers
    ) as client:
        app[CLIENT] = client
        yield


@web.middleware
async def authenticate(request, handler):
    supplied = request.headers.get("Authorization", "")
    if not hmac.compare_digest(
        supplied.encode(), f"Bearer {IMPORTER_KEY}".encode()
    ):
        raise web.HTTPUnauthorized()
    return await handler(request)


async def models(request):
    async with request.app[CLIENT].get(f"{UPSTREAM}/v1/models") as response:
        if response.status != 200:
            raise web.HTTPBadGateway()
        result = await response.json()
        result["data"] = [
            entry for entry in result["data"] if entry.get("id") == MODEL
        ]
        return web.json_response(result)


async def inference(request):
    try:
        body = await request.json()
    except ValueError:
        raise web.HTTPBadRequest(text="Expected a JSON request")
    if not isinstance(body, dict) or body.get("model") != MODEL:
        raise web.HTTPForbidden(text="Model is not available to this importer")

    async with request.app[CLIENT].post(
        f"{UPSTREAM}{request.path}", json=body
    ) as upstream:
        if upstream.status >= 400:
            return web.Response(
                status=upstream.status, text="Model service request failed"
            )
        response = web.StreamResponse(
            status=upstream.status,
            headers={
                "Content-Type": upstream.headers.get(
                    "Content-Type", "application/json"
                )
            },
        )
        await response.prepare(request)
        async for chunk in upstream.content.iter_any():
            await response.write(chunk)
        await response.write_eof()
        return response


def main():
    if not IMPORTER_KEY or not UPSTREAM_KEY:
        raise RuntimeError("Both model proxy credentials must be nonempty")
    app = web.Application(
        middlewares=[authenticate], client_max_size=16 * 1024 * 1024
    )
    app.cleanup_ctx.append(client_session)
    app.router.add_get("/v1/models", models)
    app.router.add_post("/v1/responses", inference)
    app.router.add_post("/v1/chat/completions", inference)
    web.run_app(app, sock=socket.socket(fileno=3), access_log=None)


if __name__ == "__main__":
    main()
