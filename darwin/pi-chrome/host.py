import fcntl
import json
import select
import socket
import struct
import sys
from pathlib import Path


def serve(client):
    client.settimeout(10)
    request = client.makefile("rb").readline(65537)
    if len(request) > 65536 or not request.endswith(b"\n"):
        return
    json.loads(request)
    sys.stdout.buffer.write(struct.pack("=I", len(request)) + request)
    sys.stdout.buffer.flush()

    # Disconnect on timeout so a late reply cannot reach the next caller.
    if not select.select([sys.stdin], [], [], 15)[0]:
        sys.exit("Chrome timed out")
    header = sys.stdin.buffer.read(4)
    if len(header) != 4:
        sys.exit()
    size = struct.unpack("=I", header)[0]
    if size > 16 * 1024 * 1024:
        sys.exit("Chrome response too large")
    response = sys.stdin.buffer.read(size)
    if len(response) != size:
        sys.exit()
    client.sendall(response)


directory = Path.home() / ".pi" / "chrome"
directory.mkdir(mode=0o700, parents=True, exist_ok=True)
directory.chmod(0o700)
path = directory / "bridge.sock"
with (directory / "lock").open("w") as lock, socket.socket(socket.AF_UNIX) as server:
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    path.unlink(missing_ok=True)
    server.bind(str(path))
    server.listen()
    try:
        while sys.stdin not in select.select([server, sys.stdin], [], [])[0]:
            with server.accept()[0] as client:
                try:
                    serve(client)
                except (ConnectionError, TimeoutError, ValueError):
                    continue
    finally:
        path.unlink(missing_ok=True)
