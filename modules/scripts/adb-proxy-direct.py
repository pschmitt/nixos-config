"""Expose one ADB device as a network ADB device.

Remote clients run `adb connect HOST:PORT`. This process answers as the
device's adbd would: it speaks the ADB transport protocol (CNXN, OPEN, WRTE,
OKAY, CLSE) and relays every stream to the real device through the local adb
server (`host:transport:SERIAL`, then the service). The device needs no
adb-over-TCP; USB is preferred when it is connected more than once.

Matching mirrors the adb:: zsh helpers (`adb::shell -d MATCH`): a
case-insensitive substring of the serial or of the model, product or device
name that `adb devices -l` reports.

Environment:
  MATCH                 device match string (required)
  LISTEN                space-separated listeners: ADDR:PORT or %IFACE:PORT
  PREFER_USB            1 to prefer a USB transport (default 1)
  CONNECT               space-separated HOST:PORT targets to `adb connect`, in
                        order, when no device matches (a Wi-Fi ADB device the
                        adb server lost, or a reverse tunnel to its adbd)
  CONNECT_INTERVAL      seconds between background reconnect checks
                        (default 300)
  ADB_SERVER_PORT       port of the local adb server (default 5037)
  AUTHORIZED_KEYS_FILE  adb public keys (adbkey.pub lines) allowed to
                        connect; without it every client is accepted
"""

import asyncio
import base64
import hashlib
import os
import socket
import struct
import sys

A_CNXN = 0x4E584E43
A_AUTH = 0x48545541
A_OPEN = 0x4E45504F
A_OKAY = 0x59414B4F
A_CLSE = 0x45534C43
A_WRTE = 0x45545257

AUTH_TOKEN = 1
AUTH_SIGNATURE = 2
AUTH_RSAPUBLICKEY = 3

VERSION = 0x01000001
MAX_PAYLOAD = 256 * 1024
TOKEN_SIZE = 20

# Transport features this relay does not implement itself
TRANSPORT_FEATURES = {"delayed_ack"}

SHA1_DIGEST_INFO = bytes.fromhex("3021300906052b0e03021a05000414")

MATCH = os.environ["MATCH"]
LISTEN = os.environ.get("LISTEN", "").split()
PREFER_USB = os.environ.get("PREFER_USB", "1") == "1"
ADB_SERVER_PORT = int(os.environ.get("ADB_SERVER_PORT", "5037"))
AUTHORIZED_KEYS_FILE = os.environ.get("AUTHORIZED_KEYS_FILE") or None
CONNECT = os.environ.get("CONNECT", "").split()
# Background reconnect check; a client finding no device retries sooner
CONNECT_INTERVAL = int(os.environ.get("CONNECT_INTERVAL", "300"))
CONNECT_MIN_INTERVAL = 10


def log(msg):
    print(msg, file=sys.stderr, flush=True)


def short_id(value):
    """Serials and keys identify things: log only a short hash."""
    return hashlib.sha256(value.encode()).hexdigest()[:8]


# --- local adb server -------------------------------------------------------


class AdbError(Exception):
    pass


async def server_request(request):
    """Send a host request to the adb server; return the open stream."""
    reader, writer = await asyncio.open_connection("127.0.0.1", ADB_SERVER_PORT)
    data = request.encode()
    writer.write(b"%04x" % len(data) + data)
    await writer.drain()
    status = await reader.readexactly(4)
    if status != b"OKAY":
        try:
            length = int(await reader.readexactly(4), 16)
            message = (await reader.readexactly(length)).decode(errors="replace")
        except (asyncio.IncompleteReadError, ValueError):
            message = status.decode(errors="replace")
        writer.close()
        raise AdbError(message)
    return reader, writer


async def server_query(request):
    """Send a host request whose reply is a length-prefixed string."""
    reader, writer = await server_request(request)
    try:
        length = int(await reader.readexactly(4), 16)
        return (await reader.readexactly(length)).decode(errors="replace")
    finally:
        writer.close()


async def open_device_service(serial, service):
    """Open a stream to SERVICE on the device, through the adb server."""
    reader, writer = await server_request(f"host:transport:{serial}")
    data = service.encode()
    writer.write(b"%04x" % len(data) + data)
    await writer.drain()
    status = await reader.readexactly(4)
    if status != b"OKAY":
        writer.close()
        raise AdbError(f"service refused: {status!r}")
    return reader, writer


def own_ports():
    return {entry.rsplit(":", 1)[1] for entry in LISTEN}


async def connect_device():
    """`adb connect` each CONNECT target in order until a device matches."""
    for target in CONNECT:
        try:
            result = await server_query(f"host:connect:{target}")
        except (AdbError, OSError, asyncio.IncompleteReadError) as exc:
            log(f"adb connect {target} failed: {exc}")
            continue
        log(f"adb connect {target}: {result.strip()}")
        for _ in range(10):
            await asyncio.sleep(0.5)
            if await find_device() is not None:
                return


_last_connect = 0.0


async def resolve_device():
    """Return (serial, fields) of the device to use, or None."""
    global _last_connect
    device = await find_device()
    loop = asyncio.get_running_loop()
    if device is None and CONNECT and loop.time() - _last_connect > CONNECT_MIN_INTERVAL:
        _last_connect = loop.time()
        await connect_device()
        device = await find_device()
    return device


async def find_device():
    """Return (serial, fields) of the matching device, or None."""
    want = MATCH.lower()
    ports = own_ports()
    first = usb = None
    for line in (await server_query("host:devices-l")).splitlines():
        parts = line.split()
        if len(parts) < 2 or parts[1] != "device":
            continue
        serial = parts[0]
        # Never relay to a connection that goes through this proxy itself
        # (adb connect to one of our ports, over any address of this host)
        if ":" in serial and serial.rpartition(":")[2] in ports:
            continue
        fields = dict(p.split(":", 1) for p in parts[2:] if ":" in p)
        values = [serial] + [
            fields.get(k, "") for k in ("model", "product", "device")
        ]
        if not any(want in v.lower() for v in values):
            continue
        first = first or (serial, fields)
        if "usb" in fields and usb is None:
            usb = (serial, fields)
    if PREFER_USB and usb:
        return usb
    return first


# --- adb authentication -----------------------------------------------------


def parse_adb_pubkey(text):
    """Return (n, e) of an Android-format RSA public key (adbkey.pub)."""
    blob = base64.b64decode(text.split()[0])
    words = struct.unpack_from("<I", blob, 0)[0]
    size = 4 * words
    n = int.from_bytes(blob[8:8 + size], "little")
    e = struct.unpack_from("<I", blob, 8 + 2 * size)[0]
    return n, e


def load_authorized_keys():
    if not AUTHORIZED_KEYS_FILE:
        return None
    keys = []
    with open(AUTHORIZED_KEYS_FILE, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            try:
                keys.append(parse_adb_pubkey(line))
            except (ValueError, struct.error) as exc:
                log(f"skipping unreadable key in authorized keys file: {exc}")
    return keys


def verify_signature(keys, token, signature):
    """adb signs the token as a SHA-1 digest with PKCS#1 v1.5."""
    sig = int.from_bytes(signature, "big")
    for n, e in keys:
        size = (n.bit_length() + 7) // 8
        if len(signature) != size or sig >= n:
            continue
        padding = size - 3 - len(SHA1_DIGEST_INFO) - len(token)
        expected = (
            b"\x00\x01" + b"\xff" * padding + b"\x00" + SHA1_DIGEST_INFO + token
        )
        if pow(sig, e, n).to_bytes(size, "big") == expected:
            return True
    return False


# --- client connection ------------------------------------------------------


class Stream:
    def __init__(self, local_id, remote_id, reader, writer):
        self.local_id = local_id
        self.remote_id = remote_id
        self.reader = reader
        self.writer = writer
        self.acked = asyncio.Event()
        self.acked.set()
        self.task = None


class Connection:
    def __init__(self, reader, writer):
        self.reader = reader
        self.writer = writer
        self.peer = writer.get_extra_info("peername")
        self.streams = {}
        self.next_id = 1
        self.max_payload = 4096
        self.serial = None

    def send(self, command, arg0, arg1, payload=b""):
        header = struct.pack(
            "<6I",
            command,
            arg0,
            arg1,
            len(payload),
            sum(payload) & 0xFFFFFFFF,
            command ^ 0xFFFFFFFF,
        )
        self.writer.write(header + payload)

    async def read_packet(self):
        header = await self.reader.readexactly(24)
        command, arg0, arg1, length, _, magic = struct.unpack("<6I", header)
        if magic != command ^ 0xFFFFFFFF:
            raise ValueError("bad packet magic")
        if length > 16 * 1024 * 1024:
            raise ValueError("packet too large")
        payload = await self.reader.readexactly(length) if length else b""
        return command, arg0, arg1, payload

    async def authenticate(self, keys):
        token = os.urandom(TOKEN_SIZE)
        self.send(A_AUTH, AUTH_TOKEN, 0, token)
        await self.writer.drain()
        while True:
            command, arg0, _, payload = await self.read_packet()
            if command != A_AUTH:
                continue
            if arg0 == AUTH_SIGNATURE:
                if verify_signature(keys, token, payload):
                    return True
                token = os.urandom(TOKEN_SIZE)
                self.send(A_AUTH, AUTH_TOKEN, 0, token)
                await self.writer.drain()
            elif arg0 == AUTH_RSAPUBLICKEY:
                key = payload.rstrip(b"\x00").decode(errors="replace")
                log(
                    f"{self.peer}: rejected unknown key {short_id(key)}"
                    " (add its adbkey.pub line to the authorized keys file)"
                )
                # Like adbd: leave the client "unauthorized" instead of
                # closing, which would only make it reconnect in a loop
                while True:
                    await self.read_packet()

    async def banner(self, fields):
        features = await server_query(f"host-serial:{self.serial}:features")
        features = ",".join(
            f for f in features.strip().split(",")
            if f and f not in TRANSPORT_FEATURES
        )
        props = ";".join(
            f"ro.product.{key}={fields.get(name, '')}"
            for key, name in (
                ("name", "product"),
                ("model", "model"),
                ("device", "device"),
            )
        )
        return f"device::{props};features={features}".encode()

    async def run(self):
        command, _, arg1, _ = await self.read_packet()
        if command != A_CNXN:
            raise ValueError("expected CNXN")
        self.max_payload = min(arg1, MAX_PAYLOAD) or 4096

        keys = load_authorized_keys()
        if keys is not None and not await self.authenticate(keys):
            return

        resolved = await resolve_device()
        if resolved is None:
            log(f"{self.peer}: no device matches {MATCH!r}")
            return
        self.serial, fields = resolved
        log(f"{self.peer}: connected to device {short_id(self.serial)}")
        self.send(A_CNXN, VERSION, MAX_PAYLOAD, await self.banner(fields))
        await self.writer.drain()

        while True:
            command, arg0, arg1, payload = await self.read_packet()
            if command == A_OPEN:
                service = payload.rstrip(b"\x00").decode(errors="replace")
                asyncio.ensure_future(self.open_stream(arg0, service))
            elif command == A_WRTE:
                stream = self.streams.get(arg1)
                if stream is None:
                    self.send(A_CLSE, arg1, arg0)
                    continue
                stream.writer.write(payload)
                await stream.writer.drain()
                self.send(A_OKAY, stream.local_id, stream.remote_id)
            elif command == A_OKAY:
                stream = self.streams.get(arg1)
                if stream is not None:
                    stream.acked.set()
            elif command == A_CLSE:
                stream = self.streams.pop(arg1, None)
                if stream is not None:
                    stream.writer.close()
                    if stream.task:
                        stream.task.cancel()
            elif command == A_CNXN:
                # Reconnect request: start over
                return
            await self.writer.drain()

    async def open_stream(self, remote_id, service):
        try:
            reader, writer = await open_device_service(self.serial, service)
        except (AdbError, OSError, asyncio.IncompleteReadError) as exc:
            log(f"{self.peer}: open {service.split(':')[0]}: failed: {exc}")
            self.send(A_CLSE, 0, remote_id)
            return
        local_id = self.next_id
        self.next_id += 1
        stream = Stream(local_id, remote_id, reader, writer)
        self.streams[local_id] = stream
        self.send(A_OKAY, local_id, remote_id)
        stream.task = asyncio.ensure_future(self.pump(stream))

    async def pump(self, stream):
        """Device -> client, one unacknowledged WRTE at a time."""
        try:
            while True:
                data = await stream.reader.read(self.max_payload)
                if not data:
                    break
                await stream.acked.wait()
                stream.acked.clear()
                self.send(A_WRTE, stream.local_id, stream.remote_id, data)
                await self.writer.drain()
        except (OSError, asyncio.CancelledError):
            pass
        finally:
            if self.streams.pop(stream.local_id, None) is not None:
                self.send(A_CLSE, stream.local_id, stream.remote_id)
            stream.writer.close()

    def close(self):
        for stream in self.streams.values():
            stream.writer.close()
            if stream.task:
                stream.task.cancel()
        self.streams.clear()
        self.writer.close()


async def handle_client(reader, writer):
    conn = Connection(reader, writer)
    try:
        await conn.run()
    except (asyncio.IncompleteReadError, ConnectionError):
        pass
    except (AdbError, ValueError, OSError) as exc:
        log(f"{conn.peer}: {exc}")
    finally:
        conn.close()


def listen_socket(entry):
    target, port = entry.rsplit(":", 1)
    if target.startswith("%"):
        sock = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
        sock.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        sock.setsockopt(
            socket.SOL_SOCKET, socket.SO_BINDTODEVICE, target[1:].encode()
        )
        address = ("::", int(port))
    elif ":" in target:
        sock = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
        sock.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
        address = (target.strip("[]"), int(port))
    else:
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        address = (target, int(port))
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind(address)
    sock.listen(16)
    sock.setblocking(False)
    return sock


async def keep_connected():
    """Reconnect a lost Wi-Fi ADB device before a client needs it."""
    while True:
        try:
            await resolve_device()
        except (AdbError, OSError, asyncio.IncompleteReadError) as exc:
            log(f"device check failed: {exc}")
        await asyncio.sleep(CONNECT_INTERVAL)


async def main():
    if not LISTEN:
        sys.exit("LISTEN is empty")
    if CONNECT:
        asyncio.ensure_future(keep_connected())
    servers = []
    for entry in LISTEN:
        server = await asyncio.start_server(handle_client, sock=listen_socket(entry))
        servers.append(server)
        log(f"listening on {entry}")
    await asyncio.gather(*(s.serve_forever() for s in servers))


if __name__ == "__main__":
    asyncio.run(main())
