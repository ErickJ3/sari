# Usage: python3 server.py CERT KEY
#
# Serves the fixture of run.t on 127.0.0.1: plain HTTP on one free port and
# HTTPS with the certificate CERT on another, and writes "HTTP HTTPS" to the
# file ports once both listen.

import gzip
import http.server
import os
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


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        global hits
        if self.path == "/hit":
            hits += 1
        if self.path == "/slow":
            time.sleep(5)
        if self.path in RAW:
            for part in RAW[self.path]():
                self.wfile.write(part)
            self.close_connection = True
            return
        code, headers, body = ROUTES.get(self.path, (200, [], b"slow"))
        if self.path == "/hits":
            body = str(hits).encode()
        self.send_response(code)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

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
