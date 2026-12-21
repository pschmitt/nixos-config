"""Start an independent admin conversation with Anika's actual assistant."""

import argparse
import json
import pathlib
import sys
import urllib.error
import urllib.request
import uuid


ENDPOINT = "http://127.0.0.1:8644/p/anika/v1/chat/completions"
KEY_FILE = pathlib.Path("/run/secrets/hermes/apiServer/anikaKey")


def stream_reply(key, session, messages):
    body = {
        "model": "hermes-agent",
        "messages": messages,
        "user": session,
        "stream": True,
    }
    request = urllib.request.Request(
        ENDPOINT,
        data=json.dumps(body).encode(),
        headers={
            "Authorization": f"Bearer {key}",
            "Content-Type": "application/json",
            "X-Hermes-Session-Key": session,
        },
    )
    parts = []
    with urllib.request.urlopen(request, timeout=600) as response:
        for line in response:
            if not line.startswith(b"data:"):
                continue
            data = line[5:].strip()
            if data == b"[DONE]":
                break
            event = json.loads(data)
            for choice in event.get("choices", []):
                text = choice.get("delta", {}).get("content") or ""
                parts.append(text)
                # Assistant output is data, including terminal escape codes.
                safe = "".join(
                    c for c in text if c.isprintable() or c in "\n\t"
                )
                print(safe, end="", flush=True)
    print()
    return "".join(parts)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--session", help="Resume an admin training session")
    parser.add_argument("--message", help="Send a single message and exit")
    args = parser.parse_args()
    if args.message is not None and not args.message.strip():
        parser.error("The message must not be empty")
    try:
        key = KEY_FILE.read_text().strip()
    except PermissionError:
        parser.error("Run this command as an authorized host administrator")
    session = args.session or f"admin-training-{uuid.uuid4().hex}"
    if not session.startswith("admin-training-"):
        parser.error("Only admin training sessions can be resumed here")
    print(f"Anika assistant · {session}", file=sys.stderr)
    messages = []
    while True:
        try:
            text = args.message if args.message is not None else input("You: ")
            if text == "/exit":
                return 0
            if not text.strip():
                continue
            messages.append({"role": "user", "content": text})
            answer = stream_reply(key, session, messages)
            messages.append({"role": "assistant", "content": answer})
            if args.message is not None:
                return 0
        except (EOFError, KeyboardInterrupt):
            return 0
        except urllib.error.HTTPError as error:
            print(f"Hermes returned HTTP {error.code}", file=sys.stderr)
            return 1
        except (OSError, ValueError) as error:
            print(
                f"Hermes request failed: {type(error).__name__}",
                file=sys.stderr,
            )
            return 1


if __name__ == "__main__":
    sys.exit(main())
