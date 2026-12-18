# Usage: python3 server.py CERT KEY
#
# Serves the fixture of run.t on 127.0.0.1: plain HTTP on one free port and
# HTTPS with the certificate CERT on another, and writes "HTTP HTTPS" to the
# file ports once both listen.

import gzip
import http.server
import os
import select
import socket
import ssl
import sys
import threading
import time

LIMIT = 8 << 20

STOCK = (
    '{"store": "Café Ópera", "items": [{"name": "espresso", "count": 12},'
    ' {"name": "croissant", "count": 0}, {"name": "água 😀", "count": 30}]}'
)

ROUTES = {
    "/ok": (200, [], "hello é € 😀".encode()),
    "/empty": (200, [], b""),
    "/missing": (404, [], b"not here"),
    "/moved": (301, [("Location", "/ok")], b"moved"),
    "/broken": (500, [], b"broken"),
    "/limit": (200, [], b"x" * LIMIT),
    "/large": (200, [], b"x" * (LIMIT + 1)),
    "/binary": (200, [], b"\xff\xfe"),
    "/nul": (200, [], b"a\x00b"),
    "/gzip": (200, [("Content-Encoding", "gzip")], gzip.compress(b"hello")),
    "/header": (200, [("X-Large", "x" * 200_000)], b"header"),
    "/stock": (200, [], STOCK.encode()),
    "/stock-mistyped": (200, [], STOCK.replace('"count": 0', '"count": "0"').encode()),
}


def chunked(size):
    yield b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n"
    while size > 0:
        chunk = min(size, 65536)
        yield b"%x\r\n%s\r\n" % (chunk, b"x" * chunk)
        size -= chunk
    yield b"0\r\n\r\n"


# Written as they are, bypassing the framing of BaseHTTPRequestHandler.
RAW = {
    "/chunked-limit": lambda: chunked(LIMIT),
    "/chunked-large": lambda: chunked(LIMIT + 1),
    "/short": lambda: [b"HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nonly ten b"],
}


# Requests to /hit, which /hits reports, so that a test can tell a request
# that never reached the server.
hits = 0

# The requests being answered, the most of them at once and the /hold
# numbers that came and that replied, all under one lock, which /state
# reports and clears.
lock = threading.Condition()
active = peak = 0
came = set()
replied = []


def gone(connection):
    try:
        readable, _, _ = select.select([connection], [], [], 0)
        return bool(readable) and connection.recv(1, socket.MSG_PEEK) == b""
    except OSError:
        return True


def wait(handler, ready, seconds):
    """Waits, holding lock, until ready() or the client hangs up or the
    seconds pass, and tells whether ready() held."""
    end = time.monotonic() + seconds
    while not ready():
        left = end - time.monotonic()
        if left <= 0 or gone(handler.connection):
            return False
        lock.wait(min(left, 0.05))
    return True


def partner(number):
    """/hold/N for an odd N waits for N + 1 to reply, and an even N for N - 1
    to come, so that a pair replies in reverse order. The 10 seconds only
    bound a failure: a client that sends one request at a time gets
    "N alone" instead of hanging."""
    if number % 2:
        return lambda: number + 1 in replied
    return lambda: number - 1 in came


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        global hits, active, peak
        if self.path == "/state":
            return self.state()
        if self.path == "/hit":
            hits += 1
        with lock:
            active += 1
            peak = max(peak, active)
        reply = None
        try:
            reply = self.answer()
        finally:
            # The count drops before the reply leaves, and a /hold reply is
            # recorded before its client can send another request.
            with lock:
                active -= 1
                lock.notify_all()
                if reply is not None:
                    self.wfile.write(reply)
                    if self.path.startswith("/hold/"):
                        replied.append(int(self.path[6:]))

    def state(self):
        global peak
        with lock:
            wait(self, lambda: active == 0, 10)
            numbers = " ".join(map(str, replied)) or "none"
            body = f"active {active}, peak {peak}, replies {numbers}"
            peak = 0
            came.clear()
            replied.clear()
        self.wfile.write(self.bytes(200, [], body.encode()))

    def answer(self):
        """The bytes of the reply, or None when the client hung up."""
        if self.path == "/slow":
            with lock:
                wait(self, lambda: False, 5)
            if gone(self.connection):
                return None
        if self.path.startswith("/hold/"):
            number = int(self.path[6:])
            with lock:
                came.add(number)
                lock.notify_all()
                together = wait(self, partner(number), 10)
            text = str(number) if together else f"{number} alone"
            return self.bytes(200, [], text.encode())
        if self.path in RAW:
            return b"".join(RAW[self.path]())
        code, headers, body = ROUTES.get(self.path, (200, [], b"slow"))
        if self.path == "/hits":
            body = str(hits).encode()
        return self.bytes(code, headers, body)

    def bytes(self, code, headers, body):
        lines = [f"HTTP/1.0 {code} {http.HTTPStatus(code).phrase}"]
        lines += [f"{name}: {value}" for name, value in headers]
        lines.append(f"Content-Length: {len(body)}")
        return ("\r\n".join(lines) + "\r\n\r\n").encode() + body

    def log_message(self, *arguments):
        pass


def serve(context=None):
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    server.daemon_threads = True
    if context:
        server.socket = context.wrap_socket(server.socket, server_side=True)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(sys.argv[1], sys.argv[2])
plain = serve()
secure = serve(context)
with open("ports.tmp", "w") as ports:
    ports.write(f"{plain.server_address[1]} {secure.server_address[1]}\n")
os.rename("ports.tmp", "ports")
threading.Event().wait()
